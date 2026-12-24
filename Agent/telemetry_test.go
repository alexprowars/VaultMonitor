package main

import (
	"os"
	"path/filepath"
	"testing"
	"time"
)

func TestTelemetry(t *testing.T) {
	sys := t.TempDir()
	for path, value := range map[string]string{
		"thermal/thermal_zone0/type": "x86_pkg_temp", "thermal/thermal_zone0/temp": "40000",
		"hwmon/hwmon0/name": "coretemp", "hwmon/hwmon0/temp1_input": "53200", "hwmon/hwmon0/temp2_input": "error",
		"hwmon/hwmon1/name": "amdgpu", "hwmon/hwmon1/temp1_input": "65000", "hwmon/hwmon1/power1_average": "8100000",
		"hwmon/hwmon2/name": "nvme", "hwmon/hwmon2/temp1_input": "33300",
	} {
		f := filepath.Join(sys, "class", path)
		if err := os.MkdirAll(filepath.Dir(f), 0700); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(f, []byte(value), 0600); err != nil {
			t.Fatal(err)
		}
	}
	s, err := openStore(filepath.Join(sys, "test.db"), 30)
	if err != nil {
		t.Fatal(err)
	}
	defer s.db.Close()
	now := time.Now().Truncate(time.Hour)
	appendPoint := func(i, rx int64, boot string) {
		p := hostPoint{At: now.UnixMilli() + i*5000, Uptime: i * 5000, Boot: boot, Devices: map[string]counters{"n:eth0": {0, 0, rx, rx * 2}}}
		p.readSensors(sys)
		s.append(p)
	}
	appendPoint(1, 100, "a")
	appendPoint(2, 120, "a")
	if err := s.flush(now); err != nil {
		t.Fatal(err)
	}
	appendPoint(3, 170, "a")
	appendPoint(4, 5, "a") // reset
	appendPoint(5, 999, "b")
	appendPoint(12, 1010, "b") // gap
	appendPoint(13, 1020, "b")
	for i := range 2 {
		for _, hours := range []int{24, 168, 720} {
			r, err := s.history(t.Context(), historyRequest{"host", hours}, now.Add(2*time.Minute))
			if err != nil || r.Traffic == nil || *r.Traffic != (traffic{80, 160, 15000}) {
				t.Fatal(i, err, r.Traffic)
			}
			want := []float64{53.2, 33.3, 65, 8.1}
			if len(r.Sensors) != len(want) {
				t.Fatal(r.Sensors)
			}
			for j, v := range r.Sensors {
				last := v.Values[len(v.Values)-1]
				if last == nil || *last != want[j] {
					t.Fatal(v)
				}
			}
		}
		if err := s.flush(now); err != nil {
			t.Fatal(err)
		}
	}
	appendPoint(14, 1200, "b")
	if err = s.flush(now.Add(32 * 24 * time.Hour)); err != nil {
		t.Fatal(err)
	}
	r, err := s.history(t.Context(), historyRequest{"host", 720}, now.Add(time.Hour))
	if err != nil || len(r.Sensors) != 0 || r.Traffic.Observed != 0 {
		t.Fatal("retention", err, r)
	}
}

func TestRollingVolumeAndEnergy(t *testing.T) {
	s, err := openStore(filepath.Join(t.TempDir(), "rolling.db"), 30)
	if err != nil {
		t.Fatal(err)
	}
	defer s.db.Close()
	end := time.Now().Truncate(time.Hour)
	for i, age := range []time.Duration{29 * 24 * time.Hour, 6 * 24 * time.Hour, 23 * time.Hour} {
		stamp := end.Add(-age).UnixMilli()
		for j := int64(0); j < 2; j++ {
			p := hostPoint{At: stamp + j*5000, Uptime: 10000 + j*5000, Boot: "boot",
				Devices: map[string]counters{"n:eth0": {0, 0, j * 100, j * 10}},
				Sensors: map[string]float64{},
				Energy:  map[string]energyCounter{"W package": {95000000 - j*90000000, 100000000}}}
			s.append(p)
		}
		if i == 1 {
			if err := s.flush(end); err != nil {
				t.Fatal(err)
			}
		}
	}
	for i, hours := range []int{24, 168, 720} {
		r, err := s.history(t.Context(), historyRequest{"host", hours}, end)
		if err != nil || r.Traffic == nil || *r.Traffic != (traffic{100 * int64(i+1), 10 * int64(i+1), 5000 * int64(i+1)}) {
			t.Fatalf("%dh: %+v %v", hours, r.Traffic, err)
		}
		if len(r.Sensors) != 1 || r.Sensors[0].Name != "W package" || len(r.Sensors[0].Values) != i+1 {
			t.Fatal(r.Sensors)
		}
		for _, v := range r.Sensors[0].Values {
			if v == nil || *v != 2 {
				t.Fatal("expected 2 W after energy counter wrap")
			}
		}
	}
}
