//go:build !linux

package main

import "errors"

func (*store) listen(string, uint32) (func(), error) {
	return nil, errors.New("agent service requires Linux peer credentials")
}
