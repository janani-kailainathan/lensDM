//go:build !devlogin

package auth

import "github.com/go-chi/chi/v5"

// DevLogin says that this program accepts sign-ins without Apple or Google.
const DevLogin = false

func (s *Service) devRoutes(chi.Router) {}
