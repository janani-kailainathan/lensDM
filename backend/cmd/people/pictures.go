package main

import (
	"bytes"
	"image"
	"image/color"
	"image/jpeg"
	"math"
)

// Drawings instead of photos, so that no real face is used.
const width, height = 900, 1200

type rgb [3]float64

func mix(a, b rgb, t float64) rgb {
	t = min(1, max(0, t))
	return rgb{a[0] + (b[0]-a[0])*t, a[1] + (b[1]-a[1])*t, a[2] + (b[2]-a[2])*t}
}

func hue(n int, shift, light float64) rgb {
	part := func(k float64) float64 {
		return light * (170 + 70*math.Cos(2*math.Pi*(float64(n)*0.137+shift+k)))
	}
	return rgb{part(0), part(0.33), part(0.67)}
}

func paint(at func(x, y float64) rgb) []byte {
	img := image.NewRGBA(image.Rect(0, 0, width, height))
	for y := range height {
		for x := range width {
			c := at(float64(x), float64(y))
			img.SetRGBA(x, y, color.RGBA{uint8(min(255, c[0])), uint8(min(255, c[1])), uint8(min(255, c[2])), 255})
		}
	}
	var out bytes.Buffer
	if err := jpeg.Encode(&out, img, &jpeg.Options{Quality: 85}); err != nil {
		panic(err) // only for impossible sizes
	}
	return out.Bytes()
}

// scene is a sun over hills, different for every n.
func scene(n int) []byte {
	top, low, sun := hue(n, 0.6, 0.75), hue(n, 0.05, 1.05), rgb{255, 240, 200}
	sx, sy := 200+float64(n*173%500), 380+float64(n*97%200)
	return paint(func(x, y float64) rgb {
		c := mix(top, low, y/800)
		c = mix(sun, c, (math.Hypot(x-sx, y-sy)-90)/3)
		for layer := range 4 {
			l := float64(layer)
			edge := 640 + l*130 + (60-l*8)*math.Sin(x/(150+l*40)+float64(n)*1.7+l*2) + 18*math.Sin(x/47+l+float64(n))
			if y > edge {
				c = mix(low, rgb{25, 35, 45}, 0.35+l*0.18)
			}
		}
		return c
	})
}

// portrait is a head and shoulders without a face.
func portrait(n int, longHair bool) []byte {
	back, cloth := hue(n, 0.3, 1.0), hue(n, 0.8, 0.7)
	skin, hair := rgb{196, 145, 105}, rgb{38, 28, 26}
	inside := func(x, y, cx, cy, rx, ry float64) bool {
		return math.Pow((x-cx)/rx, 2)+math.Pow((y-cy)/ry, 2) < 1
	}
	return paint(func(x, y float64) rgb {
		c := mix(back, rgb{245, 238, 228}, y/2400)
		if longHair && inside(x, y, 450, 560, 235, 330) {
			c = hair
		}
		if inside(x, y, 450, 1230, 390, 360) {
			c = cloth
		}
		if x > 385 && x < 515 && y > 650 && y < 900 {
			c = mix(skin, rgb{120, 85, 60}, 0.25)
		}
		if inside(x, y, 450, 420, 200, 230) {
			c = hair
		}
		if inside(x, y, 450, 510, 170, 220) {
			c = skin
		}
		return c
	})
}
