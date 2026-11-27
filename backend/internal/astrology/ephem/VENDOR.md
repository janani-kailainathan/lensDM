# Vendored: Astronomy Engine (C)

| | |
| --- | --- |
| Project | https://github.com/cosinekitty/astronomy |
| Version | v2.1.19 (tagged release), files from `source/c/` |
| License | MIT — `LICENSE.astronomy-engine` |
| Obtained via | Go module proxy (`github.com/cosinekitty/astronomy@v2.1.19+incompatible`, checksum-verified by sum.golang.org) |
| `astronomy.c` SHA-256 | `388920479d819713963ffd0f8ab0677944f66c6c94239ceddddd3b0d5d064432` |
| `astronomy.h` SHA-256 | `83a31011957c2b87e22f0828820f370f1a495aa4d51357bb57d714cde839dc00` |

Accuracy is about ±1 arcminute (VSOP87/ELP-derived series; Pluto by
numerical integration). The library keeps global state (a lazily built Pluto
cache and the ΔT function pointer), so `ephem.go` serialises every call with
a mutex. Do not edit these files; to upgrade, replace both, update the hashes
above and bump the Thirukanitham and Western chart versions in
`internal/astrology/charts.go` so stored charts are recomputed.
