// VaultMonitor's optional, read-only host collector. systemd supplies the
// private state directory and a volatile /run directory for the heartbeat.
package main

import (
	"context"
	_ "embed"
	"encoding/json"
	"errors"
	"flag"
	"fmt"
	"log"
	"os"
	"os/signal"
	"path/filepath"
	"strings"
	"syscall"
	"time"
)

//go:embed VERSION
var versionFile string
var version = strings.TrimSpace(versionFile)

type config struct {
	ReaderUID     uint32 `json:"readerUID"`
	Format        string `json:"format"`
	SampleSeconds int    `json:"sampleSeconds"`
	FlushSeconds  int    `json:"flushSeconds"`
	RetentionDays int    `json:"retentionDays"`
}

func readConfig(path string) (config, error) {
	var c config
	data, err := os.ReadFile(path)
	if err != nil {
		return c, err
	}
	if err = json.Unmarshal(data, &c); err != nil {
		return c, err
	}
	if c.Format != "vaultmonitor-agent-v1" || c.SampleSeconds < 1 || c.SampleSeconds > 60 ||
		c.FlushSeconds < c.SampleSeconds || c.FlushSeconds > 3600 ||
		c.RetentionDays < 1 || c.RetentionDays > 365 {
		return c, errors.New("invalid agent configuration")
	}
	return c, nil
}

type status struct {
	VMStatus      string `json:"vmStatus"`
	VMCount       int    `json:"vmCount"`
	Version       string `json:"version"`
	PID           int    `json:"pid"`
	Started       int64  `json:"started"`
	LastSample    int64  `json:"lastSample"`
	LastFlush     int64  `json:"lastFlush"`
	Buffered      int    `json:"buffered"`
	DatabaseBytes int64  `json:"databaseBytes"`
	WriteBytes    int64  `json:"writeBytes"`
	Dropped       int    `json:"dropped"`
	Fault         string `json:"fault"`
}

// This file contains service health only. It never contains host measurements.
func (s status) publish(dir string) error {
	data, err := json.Marshal(s)
	if err != nil {
		return err
	}
	tmp, err := os.CreateTemp(dir, ".status-*")
	if err != nil {
		return err
	}
	defer os.Remove(tmp.Name())
	if _, err = tmp.Write(data); err == nil {
		err = tmp.Chmod(0644)
	}
	closeErr := tmp.Close()
	if err != nil {
		return err
	}
	if closeErr != nil {
		return closeErr
	}
	return os.Rename(tmp.Name(), filepath.Join(dir, "status.json"))
}

func writeBytes() int64 {
	buf, err := os.ReadFile("/proc/self/io")
	if err != nil {
		return -1
	}
	for line := range strings.SplitSeq(string(buf), "\n") {
		var n int64
		if _, err := fmt.Sscanf(line, "write_bytes: %d", &n); err == nil {
			return n
		}
	}
	return -1
}

func serve(ctx context.Context, cfg config, stateDir, runDir string) error {
	store, err := openStore(filepath.Join(stateDir, "metrics.db"), cfg.RetentionDays)
	if err != nil {
		return err
	}
	defer store.db.Close()
	store.interval = int64(cfg.SampleSeconds) * 1000
	closeSocket, err := store.listen(runDir, cfg.ReaderUID)
	if err != nil {
		return err
	}
	defer closeSocket()
	var collector guestCollector
	defer collector.close()
	info := status{Version: version, PID: os.Getpid(), Started: time.Now().Unix()}
	sample := time.NewTicker(time.Duration(cfg.SampleSeconds) * time.Second)
	flush := time.NewTicker(time.Duration(cfg.FlushSeconds) * time.Second)
	defer sample.Stop()
	defer flush.Stop()
	report := func() error {
		info.Buffered = len(store.pending)
		info.DatabaseBytes = store.bytes()
		info.WriteBytes = writeBytes()
		info.Dropped = store.dropped
		return info.publish(runDir)
	}
	collect := func() error {
		point, err := readHost("/proc", time.Now())
		if err != nil {
			return err
		}
		point.readSensors("/sys")
		point.Guests, info.VMStatus = collector.sample(ctx)
		info.VMCount = len(point.Guests)
		store.append(point)
		info.LastSample = point.At / 1000
		return report()
	}
	if err := collect(); err != nil {
		return err
	}
	for {
		select {
		case <-ctx.Done():
			return store.flush(time.Now())
		case <-sample.C:
			if err := collect(); err != nil {
				// Preserve pending data even on a collector failure.
				return errors.Join(err, store.flush(time.Now()))
			}
		case <-flush.C:
			now := time.Now()
			if err := store.flush(now); err != nil {
				if info.Fault == "" {
					log.Printf("metrics flush: %v", err)
				}
				info.Fault = "write"
			} else {
				info.LastFlush = now.Unix()
				info.Fault = ""
			}
			if err := report(); err != nil {
				return errors.Join(err, store.flush(time.Now()))
			}
		}
	}
}

func run() error {
	path := flag.String("config", "/etc/vaultmonitor/agent.json", "agent configuration")
	showVersion := flag.Bool("version", false, "show version")
	history := flag.Bool("read-history", false, "read saved samples from a stopped service")
	flag.Parse()
	if *history {
		return readStopped()
	}
	if *showVersion {
		fmt.Println(version)
		return nil
	}
	state, runtime := os.Getenv("STATE_DIRECTORY"), os.Getenv("RUNTIME_DIRECTORY")
	if !filepath.IsAbs(state) || !filepath.IsAbs(runtime) {
		return errors.New("STATE_DIRECTORY and RUNTIME_DIRECTORY are required")
	}
	cfg, err := readConfig(*path)
	if err != nil {
		return err
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	return serve(ctx, cfg, state, runtime)
}

func main() {
	if err := run(); err != nil {
		log.Fatal(err)
	}
}
