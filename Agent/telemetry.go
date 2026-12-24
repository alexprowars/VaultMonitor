package main

import (
	"context"
	"database/sql"
	"math"
	"os"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
)

// Only sysfs attributes readable by the systemd dynamic user are used. Never
// open raw block devices, wake sleeping disks, or require elevated privileges.
func attr(path string) string {
	data, err := os.ReadFile(path)
	if err != nil {
		return ""
	}
	return strings.TrimSpace(string(data))
}
func paths(pattern string) []string { m, _ := filepath.Glob(pattern); return m }

type energyCounter struct{ microJ, limit int64 }

func (p *hostPoint) readSensors(sys string) {
	p.Sensors = make(map[string]float64)
	peak := func(key, file string) {
		raw, err := strconv.ParseInt(attr(file), 10, 64)
		if err != nil || raw < -50000 || raw > 160000 {
			return
		}
		v := float64(raw) / 1000
		if old, ok := p.Sensors[key]; !ok || v > old {
			p.Sensors[key] = v
		}
	}
	for _, dir := range paths(sys + "/class/thermal/thermal_zone*") {
		name := strings.ToLower(attr(dir + "/type"))
		if strings.Contains(name, "cpu") || name == "x86_pkg_temp" || name == "soc_thermal" {
			peak("CPU", dir+"/temp")
		}
		if strings.Contains(name, "gpu") {
			peak("GPU", dir+"/temp")
		}
	}
	for _, dir := range paths(sys + "/class/hwmon/hwmon*") {
		name := attr(dir + "/name")
		if name == "" {
			continue
		}
		device, _ := filepath.EvalSymlinks(dir + "/device")
		id := filepath.Base(device)
		if id == "." {
			id = filepath.Base(dir)
		}
		source := name + " " + id
		var key string
		switch name {
		case "coretemp", "k10temp", "zenpower", "cpu_thermal", "x86_pkg_temp", "soc_thermal", "k8temp", "cpu":
			key = "CPU"
		case "amdgpu", "nvidia", "nouveau", "i915", "xe", "radeon", "gpu_thermal":
			key = "GPU " + source
		case "nvme", "drivetemp", "hddtemp":
			if blocks := paths(dir + "/device/block/*"); len(blocks) > 0 {
				source = filepath.Base(blocks[0])
			}
			key = "Disk " + source
		}
		if key != "" {
			for _, f := range paths(dir + "/temp*_input") {
				peak(key, f)
			}
		}
		// Prefer average over instantaneous power for the same channel.
		for _, suffix := range []string{"_input", "_average"} {
			for _, f := range paths(dir + "/power*" + suffix) {
				channel := strings.TrimSuffix(filepath.Base(f), suffix)
				v, err := strconv.ParseInt(attr(f), 10, 64)
				if err == nil && v >= 0 && v < 100000000000 {
					p.Sensors["W "+source+" "+channel] = float64(v) / 1e6
				}
			}
		}
	}
	p.Energy = map[string]energyCounter{}
	for _, dir := range paths(sys + "/class/powercap/*:*") {
		// Avoid summing overlapping package, core and DRAM domains.
		if strings.Count(filepath.Base(dir), ":") != 1 {
			continue
		}
		v, err := strconv.ParseInt(attr(dir+"/energy_uj"), 10, 64)
		if err != nil || v < 0 {
			continue
		}
		maxV, _ := strconv.ParseInt(attr(dir+"/max_energy_range_uj"), 10, 64)
		p.Energy["W "+filepath.Base(dir)] = energyCounter{v, maxV}
	}
}

type traffic struct {
	RX       int64 `json:"rx"`
	TX       int64 `json:"tx"`
	Observed int64 `json:"observed"`
}

func (p *hostPoint) deltas(prev *hostPoint, elapsed int64) {
	for name, dev := range p.Devices {
		old, ok := prev.Devices[name]
		if !ok || !strings.HasPrefix(name, "n:") || dev[2] < old[2] || dev[3] < old[3] {
			continue
		}
		p.Network.RX += dev[2] - old[2]
		p.Network.TX += dev[3] - old[3]
		p.Network.Observed = elapsed
	}
	for name, v := range p.Energy {
		old, ok := prev.Energy[name]
		if !ok {
			continue
		}
		delta := v.microJ - old.microJ
		if delta < 0 && v.limit > old.microJ && old.limit == v.limit {
			delta += v.limit
		}
		watts := float64(delta) / (1000 * float64(elapsed))
		if watts >= 0 && watts < 100000 {
			p.Sensors[name] = watts
		}
	}
}

type sensorBin struct {
	total float64
	n     int
	stamp int64
}
type sensorKey struct {
	name            string
	segment, bucket int64
}

func saveTelemetry(tx *sql.Tx, points []hostPoint) error {
	stmt, err := tx.Prepare("INSERT OR REPLACE INTO traffic(stamp,rx,tx,observed) VALUES(?,?,?,?)")
	if err != nil {
		return err
	}
	defer stmt.Close()
	bins := map[sensorKey]sensorBin{}
	for _, p := range points {
		if t := p.Network; t.Observed > 0 {
			if _, err = stmt.Exec(p.At, t.RX, t.TX, t.Observed); err != nil {
				return err
			}
		}
		for name, v := range p.Sensors {
			k := sensorKey{name, p.Metrics[0].Segment, p.At / 60000}
			b := bins[k]
			b.total += v
			b.n++
			b.stamp = p.At
			bins[k] = b
		}
	}
	ins, err := tx.Prepare("INSERT OR REPLACE INTO sensors(stamp,segment,name,total,n) VALUES(?,?,?,?,?)")
	if err != nil {
		return err
	}
	defer ins.Close()
	for k, b := range bins {
		if _, err = ins.Exec(b.stamp, k.segment, k.name, b.total, b.n); err != nil {
			return err
		}
	}
	return nil
}

type sensorTrace struct {
	Name   string     `json:"name"`
	Values []*float64 `json:"values"`
}

// Read from the same WAL snapshot as the CPU curves. Match by segment as
// well as time bucket so that a reboot cannot connect unrelated samples.
func (r *historyResult) telemetry(ctx context.Context, tx *sql.Tx, start int64, pending []hostPoint) error {
	t := traffic{}
	err := tx.QueryRowContext(ctx, `SELECT COALESCE(SUM(rx),0),COALESCE(SUM(tx),0),COALESCE(SUM(observed),0)
 FROM traffic WHERE stamp>? AND stamp<=?`, start, r.Now).Scan(&t.RX, &t.TX, &t.Observed)
	if err != nil {
		return err
	}
	bins := map[sensorKey]sensorBin{}
	for _, p := range pending {
		if p.At < start || p.At > r.Now {
			continue
		}
		if p.At > start {
			t.RX += p.Network.RX
			t.TX += p.Network.TX
			t.Observed += p.Network.Observed
		}
		for name, v := range p.Sensors {
			k := sensorKey{name, p.Metrics[0].Segment, p.At / r.Step}
			b := bins[k]
			b.total += v
			b.n++
			bins[k] = b
		}
	}
	r.Traffic = &t
	rows, err := tx.QueryContext(ctx, `SELECT name,segment,stamp/?,SUM(total),SUM(n) FROM sensors
 WHERE stamp BETWEEN ? AND ? GROUP BY 1,2,3`, r.Step, start, r.Now)
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var k sensorKey
		var sum float64
		var n int
		if err = rows.Scan(&k.name, &k.segment, &k.bucket, &sum, &n); err != nil {
			return err
		}
		b := bins[k]
		b.total += sum
		b.n += n
		bins[k] = b
	}
	if err = rows.Err(); err != nil {
		return err
	}
	names := map[string]bool{}
	for k := range bins {
		names[k.name] = true
	}
	var sorted []string
	for k := range names {
		sorted = append(sorted, k)
	}
	slices.Sort(sorted)
	// Cap the wire response; never truncate a channel halfway through its graph.
	for _, name := range sorted {
		if len(r.Sensors) == 48 {
			r.Truncated = true
			break
		}
		trace := sensorTrace{Name: name, Values: make([]*float64, len(r.Points))}
		for i, p := range r.Points {
			b := bins[sensorKey{name, p.Segment, p.Time / r.Step}]
			if b.n > 0 {
				// Limit precision for compact month-long JSON responses.
				v := math.Round(b.total*100/float64(b.n)) / 100
				trace.Values[i] = &v
			}
		}
		r.Sensors = append(r.Sensors, trace)
	}
	return nil
}
