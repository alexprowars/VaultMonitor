package main

import (
	"database/sql"
	"os"
	"path/filepath"
	"testing"
	"time"
)

const uuid = "c4838e48-776d-49d4-b4b2-8daea3452331"

func TestHistoryIncludesPendingAndSurvivesRestart(t *testing.T) {
	path := filepath.Join(t.TempDir(), "metrics.db")
	s, err := openStore(path, 30)
	if err != nil {
		t.Fatal(err)
	}
	defer s.db.Close()
	now := time.Now().Truncate(time.Hour)
	base := now.UnixMilli()
	appendSample := func(i int64) {
		devices := map[string]counters{"disk": {i * 1000, i * 500, i * 100, i * 200, i * 10, i * 20}}
		s.append(hostPoint{At: base + i*5000, Boot: "hostboot", Total: i * 100, Idle: i * 20, Uptime: 5000 * i, Memory: 4096, Available: 1024, Devices: devices,
			Guests: []guestPoint{{ID: uuid, Boot: 5, CPUs: 2, CPU: i * 5000000000, Memory: 1024, Limit: 2048, Devices: devices}}})
	}
	for i := range 60 {
		appendSample(int64(i))
	}
	check := func(series string, wantCPU float64) {
		t.Helper()
		for hours := range periods {
			r, err := s.history(t.Context(), historyRequest{series, hours}, now.Add(time.Minute*5))
			if err != nil || len(r.Points) == 0 || len(r.Points) > 361 {
				t.Fatal(hours, err, r)
			}
			last := r.Points[len(r.Points)-1]
			for k, want := range map[int]float64{cpu: wantCPU, read: 200, write: 100, receive: 20, send: 40, reads: 2, writes: 4} {
				if last.Values[k] == nil || *last.Values[k] != want {
					t.Fatalf("%v %v %v %v", series, hours, k, last.Values[k])
				}
			}
			if hours == 1 && len(r.Points) != 5 {
				t.Fatal("minute count", len(r.Points))
			}
		}
	}
	check("host", 80)
	check(uuid, 50)
	if err = s.flush(now.Add(time.Minute * 5)); err != nil {
		t.Fatal(err)
	}
	check("host", 80)
	check(uuid, 50)
	s.db.Close()
	s, err = openStore(path, 30)
	if err != nil {
		t.Fatal(err)
	}
	defer s.db.Close()
	check(uuid, 50)
	appendSample(60)
	r, err := s.history(t.Context(), historyRequest{uuid, 1}, now.Add(time.Minute*6))
	if err != nil || len(r.Points) != 6 || r.Points[5].Values[cpu] != nil || r.Points[5].Segment == r.Points[4].Segment {
		t.Fatal("restart", err)
	}
	for _, bad := range []historyRequest{{uuid, 48}, {"unknown", 1}, {"../etc", 24}} {
		if _, err := s.history(t.Context(), bad, now); err == nil {
			t.Fatal("invalid request accepted")
		}
	}
	if err = s.flush(now.Add(31 * 24 * time.Hour)); err != nil {
		t.Fatal(err)
	}
	var count int
	if err = s.db.QueryRow("SELECT count(*) FROM metrics").Scan(&count); err != nil || count != 0 {
		t.Fatal("cleanup failed", err, count)
	}
}

func TestOldDatabaseReadThrough(t *testing.T) {
	path := filepath.Join(t.TempDir(), "metrics.db")
	db, err := sql.Open("sqlite", path)
	if err != nil {
		t.Fatal(err)
	}
	now := time.Now().Truncate(time.Hour)
	_, err = db.Exec(`CREATE TABLE host_samples (id INTEGER PRIMARY KEY,sampled_ms INTEGER,boot_id TEXT,uptime_ms INTEGER,cpu_ticks INTEGER,idle_ticks INTEGER,mem_total INTEGER,mem_available INTEGER);
 PRAGMA user_version=1;
 INSERT INTO host_samples VALUES (1,?,'boot',0,1,1,100,30),(2,?,'boot',5000,101,21,100,20);`, now.UnixMilli(), now.UnixMilli()+5000)
	if err != nil {
		t.Fatal(err)
	}
	db.Close()
	s, err := openStore(path, 30)
	if err != nil {
		t.Fatal(err)
	}
	defer s.db.Close()
	r, err := s.history(t.Context(), historyRequest{"host", 24}, now.Add(time.Minute))
	if err != nil || len(r.Points) != 1 {
		t.Fatal(err, r)
	}
	v := r.Points[0].Values
	if *v[cpu] != 80 || *v[ram] != 75 || v[read] != nil {
		t.Fatal(v)
	}
}

func TestDeviceCountersAndGaps(t *testing.T) {
	proc := t.TempDir()
	os.Mkdir(filepath.Join(proc, "net"), 0700)
	os.WriteFile(filepath.Join(proc, "diskstats"), []byte("8 0 nvme0n1 12 0 123 0 55 0 200\n8 1 nvme0n1p1 10 0 100 0 1 0 100"), 0600)
	os.WriteFile(filepath.Join(proc, "net/dev"), []byte(" lo: 30 0 0 0 0 0 0 0 15 0 0 0 0 0 0 0\n eth0: 20 0 0 0 0 0 0 0 10 0 0 0 0 0 0 0"), 0600)
	d := ioCounters(proc)
	if len(d) != 2 || d["d:nvme0n1"] != (counters{123 * 512, 200 * 512, -1, -1, 12, 55}) || d["n:eth0"][2] != 20 {
		t.Fatal(d)
	}
	var s = store{interval: 5000}
	for i, boot := range []int{1, 1, 2} {
		s.append(hostPoint{At: int64(i*5000 + 100), Uptime: int64(i * 5000), Boot: "a", Guests: []guestPoint{{ID: uuid, Boot: boot, CPU: int64(i * 100), CPUs: 1}}})
	}
	if s.pending[1].Metrics[1].Values[cpu] == nil || s.pending[2].Metrics[1].Values[cpu] != nil {
		t.Fatal("VM boot boundary ignored")
	}
	s.append(hostPoint{At: 100000, Uptime: 100000, Boot: "a"})
	if s.previous.Metrics[0].Segment != 100000 {
		t.Fatal("time gap ignored")
	}
}

// A full month has 43,200 minute buckets. The SSH response is bounded
// independently of the collection interval and database size.
func TestFullMonth(t *testing.T) {
	s, err := openStore(filepath.Join(t.TempDir(), "metrics.db"), 30)
	if err != nil {
		t.Fatal(err)
	}
	defer s.db.Close()
	now := time.Unix(1_800_000_000, 0).UTC()
	_, err = s.db.Exec(`WITH RECURSIVE minutes(i) AS (SELECT 0 UNION ALL SELECT i+1 FROM minutes WHERE i<43200)
    INSERT INTO metrics SELECT 'host',?-i*60000,1,12,25,4096,8192,0,20,50,30,0,2 FROM minutes`, now.UnixMilli())
	if err != nil {
		t.Fatal(err)
	}
	for _, hours := range []int{1, 24, 168, 720} {
		r, err := s.history(t.Context(), historyRequest{"host", hours}, now)
		if err != nil {
			t.Fatal(err)
		}
		want := hours*3600/int(periods[hours]) + 1
		if len(r.Points) != want || r.Points[want-1].Time != now.UnixMilli() || *r.Points[0].Values[cpu] != 25 {
			t.Fatalf("%dh: got %d points, want %d", hours, len(r.Points), want)
		}
	}
}
