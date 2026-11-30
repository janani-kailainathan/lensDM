// Package ephem computes modern (VSOP87/ELP-based) planetary positions with
// the vendored, MIT-licensed Astronomy Engine C library (astronomy.c,
// v2.1.19, see VENDOR.md). Astronomy Engine is accurate to about ±1
// arcminute, far finer than the 3°20′ navamsa or 13°20′ nakshatra
// boundaries charts are built from.
//
// Astronomy Engine keeps process-global state (a lazily built Pluto
// integration cache and a ΔT function pointer), so every call into C is
// serialised by one mutex. A full chart is a single C call, so the lock is
// held for well under a millisecond.
package ephem

/*
#cgo CFLAGS: -O2 -std=c99 -Wno-unused-function
#cgo LDFLAGS: -lm
#include "bridge.h"
*/
import "C"

import (
	"fmt"
	"sync"
	"time"

	"lensdm/internal/astrology/sky"
)

// Body indexes into Positions.Longitude.
type Body int

const (
	Sun Body = iota
	Moon
	Mercury
	Venus
	Mars
	Jupiter
	Saturn
	Uranus
	Neptune
	Pluto
	BodyCount
)

var bodyNames = [BodyCount]string{"SUN", "MOON", "MERCURY", "VENUS", "MARS", "JUPITER", "SATURN", "URANUS", "NEPTUNE", "PLUTO"}

func (b Body) String() string { return bodyNames[b] }

// Positions are apparent geocentric coordinates on the true ecliptic and
// equinox of date (tropical).
type Positions struct {
	JD        float64 // Julian day (UT)
	Longitude [BodyCount]float64
	Latitude  [BodyCount]float64
	GAST      float64 // Greenwich apparent sidereal time, degrees
}

// mu guards every call into Astronomy Engine (see package doc).
var mu sync.Mutex

// Compute returns tropical apparent positions for the instant t.
func Compute(t time.Time) (Positions, error) {
	jd := sky.JulianDay(t)
	var (
		lon, lat [BodyCount]C.double
		gast     C.double
	)
	mu.Lock()
	status := C.lensdm_apparent_longitudes(C.double(jd-sky.J2000), &lon[0], &lat[0], &gast)
	mu.Unlock()
	if status != 0 {
		return Positions{}, fmt.Errorf("astronomy engine: status %d for %s", int(status), t.UTC().Format(time.RFC3339))
	}
	p := Positions{JD: jd, GAST: sky.Norm(float64(gast) * 15)}
	for i := range p.Longitude {
		p.Longitude[i] = sky.Norm(float64(lon[i]))
		p.Latitude[i] = float64(lat[i])
	}
	return p, nil
}
