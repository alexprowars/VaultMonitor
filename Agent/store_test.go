package main

import (
	"os"
	"path/filepath"
	"testing"
	"time"
)

func TestSamplesAreBufferedAndFlushedAtomically(t *testing.T) {
	path := filepath.Join(t.TempDir(), "metrics.db")
	s, err := openStore(path, 30)
	if err != nil {
		t.Fatal(err)
	}
	defer s.db.Close()
	count := func(want int) {
		t.Helper()
		var got int
		if err := s.db.QueryRow("SELECT count(*) FROM host_samples").Scan(&got); err != nil || got != want {
			t.Fatalf("rows %d want %d: %v", got, want, err)
		}
	}
	var mode string
	if err := s.db.QueryRow("PRAGMA journal_mode").Scan(&mode); err != nil || mode != "wal" {
		t.Fatal(mode, err)
	}
	now := time.Now()
	for i := range 60 {
		s.append(hostPoint{At: now.Add(time.Duration(i) * 5 * time.Second).UnixMilli(), Total: int64(i)})
	}
	count(0)
	_, err = s.db.Exec("CREATE TRIGGER reject BEFORE INSERT ON host_samples WHEN NEW.cpu_ticks=50 BEGIN SELECT RAISE(FAIL,'io'); END")
	if err != nil {
		t.Fatal(err)
	}
	if s.flush(now) == nil || len(s.pending) != 60 {
		t.Fatal("failed transaction lost samples")
	}
	count(0)
	if _, err := s.db.Exec("DROP TRIGGER reject"); err != nil {
		t.Fatal(err)
	}
	if err := s.flush(now); err != nil {
		t.Fatal(err)
	}
	count(60)
	if err := s.flush(now); err != nil {
		t.Fatal(err)
	}
	count(60)
	later := now.Add(31 * 24 * time.Hour)
	s.append(hostPoint{At: later.UnixMilli()})
	if err := s.flush(later); err != nil {
		t.Fatal(err)
	}
	count(1)
	if len(s.pending) != 0 || s.bytes() <= 0 {
		t.Fatal("invalid flush")
	}
}

func TestBoundedBuffer(t *testing.T) {
	var s store
	for i := range capacity + 3 {
		s.append(hostPoint{At: int64(i)})
	}
	if len(s.pending) != capacity || s.dropped != 3 || s.pending[0].At != 3 {
		t.Fatal("buffer overflow")
	}
}

func TestHostAndConfiguration(t *testing.T) {
	dir := t.TempDir()
	write := func(name, value string) {
		p := filepath.Join(dir, name)
		if err := os.MkdirAll(filepath.Dir(p), 0700); err != nil {
			t.Fatal(err)
		}
		if err := os.WriteFile(p, []byte(value), 0600); err != nil {
			t.Fatal(err)
		}
	}
	write("sys/kernel/random/boot_id", "boot-A")
	write("uptime", "123.5 9.0")
	write("stat", "cpu  1 2 3 4 5 6 7 8 9 10\ncpu0 15")
	write("meminfo", "MemTotal:    200 kB\nMemAvailable: 100 kB")
	point, err := readHost(dir, time.Now())
	if err != nil || point.Idle != 9 || point.Total != 36 || point.Memory != 204800 || point.Available != 102400 || point.Uptime != 123500 {
		t.Fatal(point, err)
	}
	write("config", `{"format":"vaultmonitor-agent-v1","sampleSeconds":5,"flushSeconds":300,"retentionDays":30}`)
	if _, err := readConfig(filepath.Join(dir, "config")); err != nil {
		t.Fatal(err)
	}
	write("config", "{}")
	if _, err := readConfig(filepath.Join(dir, "config")); err == nil {
		t.Fatal("invalid configuration accepted")
	}
}
