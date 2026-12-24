package main

import (
	"database/sql"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"

	_ "modernc.org/sqlite"
)

// Store counters, not a percent computed across a possible reboot.
type hostPoint struct {
	At, Uptime, Total, Idle, Memory, Available int64
	Boot                                       string
	Devices                                    map[string]counters
	Guests                                     []guestPoint
	Metrics                                    []metric
	Sensors                                    map[string]float64
	Energy                                     map[string]energyCounter
	Network                                    traffic
}

func readHost(proc string, now time.Time) (hostPoint, error) {
	p := hostPoint{At: now.UnixMilli()}
	read := func(name string) (string, error) {
		b, err := os.ReadFile(filepath.Join(proc, name))
		return strings.TrimSpace(string(b)), err
	}
	id, err := read("sys/kernel/random/boot_id")
	if err != nil {
		return p, err
	}
	p.Boot = id
	uptime, err := read("uptime")
	if err != nil {
		return p, err
	}
	var seconds float64
	if _, err = fmt.Sscan(uptime, &seconds); err != nil {
		return p, err
	}
	p.Uptime = int64(seconds * 1000)
	cpu, err := read("stat")
	if err != nil {
		return p, err
	}
	var t [8]int64
	if _, err = fmt.Sscanf(cpu, "cpu %d %d %d %d %d %d %d %d", &t[0], &t[1], &t[2], &t[3], &t[4], &t[5], &t[6], &t[7]); err != nil {
		return p, err
	}
	for _, n := range t {
		p.Total += n
	}
	p.Idle = t[3] + t[4]
	mem, err := read("meminfo")
	if err != nil {
		return p, err
	}
	p.Available = -1
	for line := range strings.SplitSeq(mem, "\n") {
		if strings.HasPrefix(line, "MemTotal:") {
			_, err = fmt.Sscanf(line, "MemTotal: %d kB", &p.Memory)
		}
		if strings.HasPrefix(line, "MemAvailable:") {
			_, err = fmt.Sscanf(line, "MemAvailable: %d kB", &p.Available)
		}
		if err != nil {
			return p, err
		}
	}
	if p.Memory <= 0 || p.Available < 0 || p.Available > p.Memory || p.Boot == "" {
		return p, errors.New("invalid host sample")
	}
	p.Memory *= 1024
	p.Available *= 1024
	p.Devices = ioCounters(proc)
	return p, nil
}

const capacity = 4096

type store struct {
	mu          sync.Mutex
	interval    int64
	previous    hostPoint
	db          *sql.DB
	path        string
	keepDays    int
	nextCleanup time.Time
	pending     []hostPoint
	dropped     int
}

func openStore(path string, days int) (*store, error) {
	db, err := sql.Open("sqlite", path)
	if err != nil {
		return nil, err
	}
	db.SetMaxOpenConns(1)
	var schema int
	if err := db.QueryRow("PRAGMA user_version").Scan(&schema); err != nil || schema > 1 {
		db.Close()
		return nil, errors.New("unreadable database or newer schema")
	}
	_, err = db.Exec(`PRAGMA busy_timeout=5000;
        PRAGMA journal_mode=WAL;
        PRAGMA synchronous=FULL;
        PRAGMA temp_store=MEMORY;
        CREATE TABLE IF NOT EXISTS host_samples (
            id INTEGER PRIMARY KEY, sampled_ms INTEGER NOT NULL, boot_id TEXT NOT NULL,
            uptime_ms INTEGER NOT NULL, cpu_ticks INTEGER NOT NULL, idle_ticks INTEGER NOT NULL,
            mem_total INTEGER NOT NULL, mem_available INTEGER NOT NULL
        );
        CREATE INDEX IF NOT EXISTS host_time ON host_samples(sampled_ms);
        CREATE TABLE IF NOT EXISTS metrics (
            series TEXT NOT NULL, stamp INTEGER NOT NULL, segment INTEGER NOT NULL, n INTEGER NOT NULL,
            cpu REAL, ram REAL, capacity REAL, rd REAL, wr REAL, rx REAL, tx REAL, rd_ops REAL, wr_ops REAL,
            PRIMARY KEY (series,stamp)
        ) WITHOUT ROWID;
        CREATE INDEX IF NOT EXISTS metric_time ON metrics(stamp);
        CREATE TABLE IF NOT EXISTS traffic (stamp INTEGER PRIMARY KEY, rx INTEGER NOT NULL, tx INTEGER NOT NULL, observed INTEGER NOT NULL);
        CREATE TABLE IF NOT EXISTS sensors (stamp INTEGER NOT NULL, segment INTEGER NOT NULL, name TEXT NOT NULL, total REAL NOT NULL, n INTEGER NOT NULL, PRIMARY KEY(stamp,name)) WITHOUT ROWID;
        CREATE TABLE IF NOT EXISTS legacy (id INTEGER PRIMARY KEY, until_ms INTEGER NOT NULL);
        INSERT OR IGNORE INTO legacy SELECT 1,COALESCE(MAX(sampled_ms),0) FROM host_samples;`)
	if err == nil && schema == 0 {
		_, err = db.Exec("PRAGMA user_version=1")
	}
	if err != nil {
		db.Close()
		return nil, err
	}
	return &store{db: db, path: path, keepDays: days, interval: 5000, pending: make([]hostPoint, 0, capacity)}, nil
}

func (s *store) bytes() int64 {
	var size int64
	for _, suffix := range []string{"", "-wal", "-shm"} {
		if f, err := os.Stat(s.path + suffix); err == nil {
			size += f.Size()
		}
	}
	return size
}

func (s *store) append(p hostPoint) {
	s.mu.Lock()
	defer s.mu.Unlock()
	p.Metrics = compute(&p, &s.previous, s.interval)
	s.previous = p
	p.Energy = nil
	p.Devices = nil
	p.Guests = nil
	if len(s.pending) == capacity {
		// Only reached after a failed flush. Bound memory during a prolonged outage.
		copy(s.pending, s.pending[1:])
		s.pending = s.pending[:capacity-1]
		s.dropped++
	}
	s.pending = append(s.pending, p)
}

func (s *store) flush(now time.Time) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if len(s.pending) == 0 {
		return nil
	}
	tx, err := s.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	stmt, err := tx.Prepare(`INSERT INTO host_samples
        (sampled_ms,boot_id,uptime_ms,cpu_ticks,idle_ticks,mem_total,mem_available)
        VALUES(?,?,?,?,?,?,?)`)
	if err != nil {
		return err
	}
	defer stmt.Close()
	for _, p := range s.pending {
		if _, err := stmt.Exec(p.At, p.Boot, p.Uptime, p.Total, p.Idle, p.Memory, p.Available); err != nil {
			return err
		}
	}
	if err = saveMetrics(tx, s.pending); err != nil {
		return err
	}
	if err = saveTelemetry(tx, s.pending); err != nil {
		return err
	}
	cleanup := !now.Before(s.nextCleanup)
	if cleanup {
		cutoff := now.Add(-time.Duration(s.keepDays) * 24 * time.Hour).UnixMilli()
		if _, err = tx.Exec("DELETE FROM host_samples WHERE sampled_ms < ?", cutoff); err != nil {
			return err
		}
		for _, query := range []string{"DELETE FROM traffic WHERE stamp < ?", "DELETE FROM sensors WHERE stamp < ?"} {
			if _, err = tx.Exec(query, cutoff); err != nil {
				return err
			}
		}
		if _, err = tx.Exec("DELETE FROM metrics WHERE stamp < ?", cutoff); err != nil {
			return err
		}
	}
	if err := tx.Commit(); err != nil {
		return err
	}
	clear(s.pending)
	s.pending = s.pending[:0]
	if cleanup {
		s.nextCleanup = now.Add(24 * time.Hour)
	}
	return nil
}
