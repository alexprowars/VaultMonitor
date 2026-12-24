package main

import (
	"math"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
)

// Match the whole disks in the SSH snapshot. Partitions, LVM volumes and
// loop devices must not count the same physical transfer a second time.
var wholeDisk = regexp.MustCompile("^(sd[a-z]+|hd[a-z]+|x?vd[a-z]+|nvme[0-9]+n[0-9]+|mmcblk[0-9]+|dasd[a-z]+|pmem[0-9]+)$")

type counters [6]int64 // read/write bytes, received/sent bytes, read/write operations

func ioCounters(proc string) map[string]counters {
	result := make(map[string]counters)
	parse := func(fields []string, positions ...int) []int64 {
		out := make([]int64, len(positions))
		for i, index := range positions {
			n, err := strconv.ParseInt(fields[index], 10, 64)
			if err != nil || n < 0 {
				return nil
			}
			out[i] = n
		}
		return out
	}
	disks, _ := os.ReadFile(filepath.Join(proc, "diskstats"))
	for line := range strings.SplitSeq(string(disks), "\n") {
		f := strings.Fields(line)
		if len(f) < 10 || !wholeDisk.MatchString(f[2]) {
			continue
		}
		if n := parse(f, 5, 9, 3, 7); n != nil {
			result["d:"+f[2]] = counters{n[0] * 512, n[1] * 512, -1, -1, n[2], n[3]}
		}
	}
	net, _ := os.ReadFile(filepath.Join(proc, "net/dev"))
	for line := range strings.SplitSeq(string(net), "\n") {
		name, fields, ok := strings.Cut(line, ":")
		name = strings.TrimSpace(name)
		f := strings.Fields(fields)
		if !ok || name == "lo" || len(f) < 16 {
			continue
		}
		if n := parse(f, 0, 8); n != nil {
			result["n:"+name] = counters{-1, -1, n[0], n[1], -1, -1}
		}
	}
	return result
}

type guestPoint struct {
	ID            string
	Boot          int
	CPUs          int
	CPU           int64
	Memory, Limit int64
	Devices       map[string]counters
}

// Missing counters stay absent in storage and on the wire. The segment
// changes at restarts, unplugged VMs and gaps in collection.
const (
	cpu = iota
	ram
	size
	read
	write
	receive
	send
	reads
	writes
	dimensions
)

type metric struct {
	Series      string
	At, Segment int64
	Values      [dimensions]*float64
}

func number(n float64) *float64 { return &n }

func (m *metric) rates(previous, current map[string]counters, seconds float64) {
	for name, next := range current {
		prev, ok := previous[name]
		if !ok {
			continue
		}
		for i, n := range next {
			if n < 0 || prev[i] < 0 || n < prev[i] {
				continue
			}
			if m.Values[read+i] == nil {
				m.Values[read+i] = number(0)
			}
			*m.Values[read+i] += float64(n-prev[i]) / seconds
		}
	}
}

func compute(p, prev *hostPoint, interval int64) []metric {
	elapsed := p.Uptime - prev.Uptime
	gap := p.At - prev.At
	continuous := prev.Boot == p.Boot && gap > 0 && gap <= interval*3 &&
		elapsed > 0 && elapsed <= interval*3 && len(prev.Metrics) > 0
	host := metric{Series: "host", At: p.At, Segment: p.At}
	host.Values[ram] = number(float64(p.Memory - p.Available))
	host.Values[size] = number(float64(p.Memory))
	if continuous {
		host.Segment = prev.Metrics[0].Segment
		p.deltas(prev, elapsed)
		total, idle := p.Total-prev.Total, p.Idle-prev.Idle
		if total > 0 && idle >= 0 && idle <= total {
			host.Values[cpu] = number(100 * float64(total-idle) / float64(total))
		}
		host.rates(prev.Devices, p.Devices, float64(elapsed)/1000)
	}
	result := []metric{host}
	previous := make(map[string]int)
	if continuous {
		for i, vm := range prev.Guests {
			previous[vm.ID] = i
		}
	}
	for _, vm := range p.Guests {
		m := metric{Series: vm.ID, At: p.At, Segment: p.At}
		if vm.Memory >= 0 {
			m.Values[ram] = number(float64(vm.Memory))
		}
		if vm.Limit > 0 {
			m.Values[size] = number(float64(vm.Limit))
		}
		if i, ok := previous[vm.ID]; ok && prev.Guests[i].Boot == vm.Boot {
			old := prev.Guests[i]
			if vm.CPU < 0 || old.CPU < 0 || vm.CPU >= old.CPU {
				m.Segment = prev.Metrics[i+1].Segment
				if vm.CPUs > 0 && vm.CPU >= 0 && old.CPU >= 0 && vm.CPUs == old.CPUs {
					m.Values[cpu] = number(math.Min(100, float64(vm.CPU-old.CPU)/float64(elapsed)/10000/float64(vm.CPUs)))
				}
				m.rates(old.Devices, vm.Devices, float64(elapsed)/1000)
			}
		}
		result = append(result, m)
	}
	return result
}
