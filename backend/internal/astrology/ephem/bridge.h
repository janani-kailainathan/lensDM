#ifndef LENSDM_EPHEM_BRIDGE_H
#define LENSDM_EPHEM_BRIDGE_H

#define LENSDM_BODY_COUNT 10

// Apparent geocentric longitudes/latitudes (true ecliptic and equinox of
// date, aberration and light-time corrected) for Sun, Moon, Mercury, Venus,
// Mars, Jupiter, Saturn, Uranus, Neptune, Pluto, plus Greenwich apparent
// sidereal time in hours. ut is days since J2000 UT. Returns 0 on success,
// otherwise an astro_status_t code.
int lensdm_apparent_longitudes(double ut, double lon[LENSDM_BODY_COUNT], double lat[LENSDM_BODY_COUNT], double *gast_hours);

#endif
