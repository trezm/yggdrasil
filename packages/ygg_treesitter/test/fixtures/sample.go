// Package server serves.
package server

import "fmt"

// Limit is the limit.
const Limit = 10

var (
	count   int
	verbose = false
)

// Server handles requests.
type Server[T any] struct {
	// Name of the server.
	Name string
	data T
}

type Handler interface {
	Handle(req Request) error
}

type ID = string

// Handle handles.
func (s *Server[T]) Handle(req Request) error {
	parsed := parse(req)
	s.router.Route(parsed).Finish()
	fmt.Println("done")
	result := Map[int](values, double)
	return pkg.Generic[string](result)
}

func (Server[T]) name() string { return "" }

func NewServer() *Server[int] {
	inner := func() { helper() }
	inner()
	return &Server[int]{}
}
