package main

import (
	"bufio"
	"context"
	_ "embed"
	"encoding/json"
	"io"
	"os"
	"os/exec"
	"time"
)

//go:embed guests.py
var guestScript string

// Only one long-lived interpreter. Failed connections are retried without
// delaying the next host samples. No installation or privilege escalation.
type guestCollector struct {
	process *exec.Cmd
	input   io.WriteCloser
	output  *bufio.Scanner
	retry   time.Time
	status  string
}

func (g *guestCollector) close() {
	if g.process != nil {
		g.input.Close()
		g.process.Process.Kill()
		g.process.Wait()
		g.process = nil
	}
}

func (g *guestCollector) connect() bool {
	cmd := exec.Command("/usr/bin/python3", "-I", "-B", "-c", guestScript)
	in, err := cmd.StdinPipe()
	if err != nil {
		return false
	}
	out, err := cmd.StdoutPipe()
	if err != nil || cmd.Start() != nil {
		in.Close()
		return false
	}
	g.process, g.input, g.output = cmd, in, bufio.NewScanner(out)
	g.output.Buffer(nil, 4<<20)
	return true
}

func (g *guestCollector) sample(ctx context.Context) ([]guestPoint, string) {
	if time.Now().Before(g.retry) {
		return nil, g.status
	}
	if g.process == nil {
		_, legacy := os.Stat("/run/libvirt/libvirt-sock-ro")
		_, modular := os.Stat("/run/libvirt/virtqemud-sock-ro")
		if legacy != nil && modular != nil {
			g.status = "unavailable"
			g.retry = time.Now().Add(time.Minute)
			return nil, g.status
		}
		if !g.connect() {
			g.status = "unavailable"
			g.retry = time.Now().Add(time.Minute)
			return nil, g.status
		}
	}
	var guests []guestPoint
	done := make(chan struct{})
	go func() {
		defer close(done)
		if _, err := io.WriteString(g.input, "sample\n"); err == nil && g.output.Scan() {
			if json.Unmarshal(g.output.Bytes(), &guests) != nil {
				guests = nil
			}
		}
	}()
	select {
	case <-done:
	case <-time.After(2 * time.Second):
		g.process.Process.Kill()
		<-done
	case <-ctx.Done():
		g.process.Process.Kill()
		<-done
	}
	if guests == nil {
		g.close()
		g.status = "error"
		g.retry = time.Now().Add(30 * time.Second)
	} else {
		g.status = "ready"
	}
	return guests, g.status
}
