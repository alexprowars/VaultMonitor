package main

import (
	"net"
	"os"
	"path/filepath"
	"syscall"
	"time"
)

// Local IPC only. The installer records the invoking sudo user's UID in
// root-owned configuration. Never trust a UID in a request.
func allowedPeer(conn *net.UnixConn, owner uint32) bool {
	raw, err := conn.SyscallConn()
	if err != nil {
		return false
	}
	allowed := false
	err = raw.Control(func(fd uintptr) {
		cred, err := syscall.GetsockoptUcred(int(fd), syscall.SOL_SOCKET, syscall.SO_PEERCRED)
		allowed = err == nil && (cred.Uid == 0 || cred.Uid == owner)
	})
	return err == nil && allowed
}

func (s *store) listen(dir string, owner uint32) (func(), error) {
	path := filepath.Join(dir, "history.sock")
	if err := os.Remove(path); err != nil && !os.IsNotExist(err) {
		return nil, err
	}
	listener, err := net.ListenUnix("unix", &net.UnixAddr{Name: path, Net: "unix"})
	if err != nil {
		return nil, err
	}
	if err = os.Chmod(path, 0666); err != nil {
		listener.Close()
		return nil, err
	}
	slots := make(chan struct{}, 3)
	go func() {
		for {
			conn, err := listener.AcceptUnix()
			if err != nil {
				return
			}
			if !allowedPeer(conn, owner) {
				conn.Close()
				continue
			}
			select {
			case slots <- struct{}{}:
				go func() {
					defer func() { conn.Close(); <-slots }()
					conn.SetDeadline(time.Now().Add(10 * time.Second))
					_ = s.respond(conn, conn)
				}()
			default:
				conn.Close()
			}
		}
	}()
	return func() { listener.Close() }, nil
}
