package main

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"io"
	"os"
	"regexp"
	"slices"
	"time"
)

// Missing observations don't count as zero.
type bucket struct {
	stamp, segment int64
	n              int
	totals         [dimensions]float64
	counts         [dimensions]int
}

func (b *bucket) add(t, segment int64, values [dimensions]*float64, n int) {
	b.stamp = t
	b.segment = segment
	b.n += n
	for i, v := range values {
		if v != nil {
			b.totals[i] += *v * float64(n)
			b.counts[i] += n
		}
	}
}
func (b *bucket) mean() (v [dimensions]*float64) {
	for i, n := range b.counts {
		if n > 0 {
			v[i] = number(b.totals[i] / float64(n))
		}
	}
	return
}

// Write minute summaries inside the same transaction as the original host
// counters. A flush that splits a minute creates two weighted sub-buckets.
func saveMetrics(tx *sql.Tx, points []hostPoint) error {
	stmt, err := tx.Prepare("INSERT OR REPLACE INTO metrics VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?)")
	if err != nil {
		return err
	}
	defer stmt.Close()
	save := func(id string, b *bucket) error {
		v := b.mean()
		_, err := stmt.Exec(id, b.stamp, b.segment, b.n, v[cpu], v[ram], v[size], v[read], v[write], v[receive], v[send], v[reads], v[writes])
		return err
	}
	active := map[string]*bucket{}
	for _, p := range points {
		for _, m := range p.Metrics {
			b := active[m.Series]
			if b != nil && (m.At/60000 != b.stamp/60000 || b.segment != m.Segment) {
				if err = save(m.Series, b); err != nil {
					return err
				}
				b = nil
			}
			if b == nil {
				b = &bucket{}
				active[m.Series] = b
			}
			b.add(m.At, m.Segment, m.Values, 1)
		}
	}
	for id, b := range active {
		if err = save(id, b); err != nil {
			return err
		}
	}
	return nil
}

type historyRequest struct {
	Series string
	Hours  int
}

var seriesName = regexp.MustCompile("^(host|[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12})$")
var periods = map[int]int64{1: 60, 24: 300, 168: 1800, 720: 7200}

type chartPoint struct {
	Time    int64                `json:"time"`
	Segment int64                `json:"segment"`
	Values  [dimensions]*float64 `json:"values"`
}
type historyResult struct {
	Traffic   *traffic      `json:"traffic,omitempty"`
	Sensors   []sensorTrace `json:"sensors,omitempty"`
	Truncated bool          `json:"truncated,omitempty"`
	Now       int64         `json:"now"`
	Step      int64         `json:"step"`
	Points    []chartPoint  `json:"points"`
}

// Capture the WAL snapshot and the pending points under the same lock.
// Release it before reading rows so a month query never blocks collection.
func (s *store) history(ctx context.Context, r historyRequest, now time.Time) (historyResult, error) {
	result := historyResult{Now: now.UnixMilli(), Step: periods[r.Hours] * 1000, Points: []chartPoint{}}
	if result.Step == 0 || !seriesName.MatchString(r.Series) {
		return result, errors.New("invalid history request")
	}
	start := result.Now - int64(r.Hours)*3600000
	uri := "file:" + s.path + "?mode=ro&_pragma=query_only(1)&_pragma=busy_timeout(2000)"
	if s.db == nil {
		uri += "&immutable=1"
	}
	db, err := sql.Open("sqlite", uri)
	if err != nil {
		return result, err
	}
	defer db.Close()
	tx, err := db.BeginTx(ctx, &sql.TxOptions{ReadOnly: true})
	if err != nil {
		return result, err
	}
	defer tx.Rollback()
	var legacy int64
	s.mu.Lock()
	err = tx.QueryRowContext(ctx, "SELECT until_ms FROM legacy WHERE id=1").Scan(&legacy)
	points := slices.Clone(s.pending)
	s.mu.Unlock()
	if err != nil {
		return result, err
	}

	buckets := map[int64]*bucket{}
	add := func(at, segment int64, v [dimensions]*float64, n int) {
		if at < start || at > result.Now {
			return
		}
		key := at / result.Step
		b := buckets[key]
		// Keep only the newest continuous interval in a boundary bucket.
		if b != nil && b.stamp > at {
			return
		}
		if b == nil || b.segment != segment {
			b = &bucket{}
			buckets[key] = b
		}
		b.add(at, segment, v, n)
	}
	if r.Series == "host" && legacy >= start {
		if err := readLegacy(ctx, tx, start, legacy, add); err != nil {
			return result, err
		}
	}
	rows, err := tx.QueryContext(ctx, "SELECT stamp,segment,n,cpu,ram,capacity,rd,wr,rx,tx,rd_ops,wr_ops FROM metrics WHERE series=? AND stamp BETWEEN ? AND ? ORDER BY stamp", r.Series, start, result.Now)
	if err != nil {
		return result, err
	}
	defer rows.Close()
	for rows.Next() {
		var v [dimensions]*float64
		var t, segment int64
		var n int
		if err = rows.Scan(&t, &segment, &n, &v[cpu], &v[ram], &v[size], &v[read], &v[write], &v[receive], &v[send], &v[reads], &v[writes]); err != nil {
			return result, err
		}
		add(t, segment, v, n)
	}
	if err = rows.Err(); err != nil {
		return result, err
	}
	for _, p := range points {
		for _, m := range p.Metrics {
			if m.Series == r.Series {
				add(m.At, m.Segment, m.Values, 1)
				break
			}
		}
	}
	for key := start / result.Step; key <= result.Now/result.Step; key++ {
		if b := buckets[key]; b != nil {
			result.Points = append(result.Points, chartPoint{b.stamp, b.segment, b.mean()})
		}
	}
	if r.Series == "host" {
		err = result.telemetry(ctx, tx, start, points)
	}
	return result, err
}

// Version 1.0 stored only raw host CPU and RAM. Read those rows in place
// without rewriting the existing database during an upgrade.
func readLegacy(ctx context.Context, tx *sql.Tx, start, legacy int64, add func(int64, int64, [dimensions]*float64, int)) error {
	rows, err := tx.QueryContext(ctx, `SELECT MAX(sampled_ms), MIN(sampled_ms-uptime_ms),
      MAX(cpu_ticks)-MIN(cpu_ticks), MAX(idle_ticks)-MIN(idle_ticks), AVG(mem_total-mem_available),AVG(mem_total),COUNT(*)
      FROM host_samples WHERE sampled_ms BETWEEN ? AND ? GROUP BY sampled_ms/60000,boot_id ORDER BY 1`, start, legacy)
	if err != nil {
		return err
	}
	defer rows.Close()
	var prior, boot, segment int64
	for rows.Next() {
		var t, started int64
		var total, idle, used, mem float64
		var n int
		if err = rows.Scan(&t, &started, &total, &idle, &used, &mem, &n); err != nil {
			return err
		}
		if prior == 0 || t-prior > 120000 || started-boot > 1000 || boot-started > 1000 {
			segment = t
		}
		prior, boot = t, started
		var v [dimensions]*float64
		v[ram], v[size] = &used, &mem
		if total > 0 && idle >= 0 && idle <= total {
			v[cpu] = number(100 * (1 - idle/total))
		}
		add(t, segment, v, n)
	}
	return rows.Err()
}

func (s *store) respond(reader io.Reader, writer io.Writer) error {
	var r historyRequest
	if err := json.NewDecoder(io.LimitReader(reader, 512)).Decode(&r); err != nil {
		return err
	}
	ctx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
	defer cancel()
	result, err := s.history(ctx, r, time.Now())
	if err != nil {
		return err
	}
	return json.NewEncoder(writer).Encode(result)
}

func readStopped() error {
	store := store{path: "/var/lib/vaultmonitor-agent/metrics.db"}
	return store.respond(os.Stdin, os.Stdout)
}
