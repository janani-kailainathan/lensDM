// Thin C bridge: one cgo call computes every body for one instant, so a
// chart costs a single Go→C transition and a single mutex acquisition.
#include "bridge.h"
#include "astronomy.h"

static const astro_body_t bodies[LENSDM_BODY_COUNT] = {
    BODY_SUN, BODY_MOON, BODY_MERCURY, BODY_VENUS, BODY_MARS,
    BODY_JUPITER, BODY_SATURN, BODY_URANUS, BODY_NEPTUNE, BODY_PLUTO,
};

int lensdm_apparent_longitudes(double ut, double lon[LENSDM_BODY_COUNT], double lat[LENSDM_BODY_COUNT], double *gast_hours)
{
    astro_time_t t = Astronomy_TimeFromDays(ut);
    for (int i = 0; i < LENSDM_BODY_COUNT; i++) {
        astro_vector_t v = Astronomy_GeoVector(bodies[i], t, ABERRATION);
        if (v.status != ASTRO_SUCCESS)
            return (int)v.status;
        astro_ecliptic_t e = Astronomy_Ecliptic(v);
        if (e.status != ASTRO_SUCCESS)
            return (int)e.status;
        lon[i] = e.elon;
        lat[i] = e.elat;
    }
    *gast_hours = Astronomy_SiderealTime(&t);
    return 0;
}
