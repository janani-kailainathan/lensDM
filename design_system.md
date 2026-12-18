# Design System: Sri Lankan Matrimony Platform

> **iOS app (since 10 Dec 2026):** SF Pro on the iOS type ramp and Liquid
> Glass, coloured with the single "Modern Heritage" palette (maroon #8E1B3A /
> rose #E05275, antique gold, warm ivory #FAF8F5, charcoal #121011), which
> replaces the colours below for the app. People choose only light, dark or
> automatic. See `ios/README.md` and `ios/LensDM/DesignSystem/Palettes/ModernHeritage.swift`.
> The iOS chrome is stock iOS (system sheets, bars, lists and buttons),
> tinted with the brand red instead of iOS blue: see "Design rule" in
> `ios/README.md`.

## 1. Visual Direction & Cultural Context
Designed specifically for the **Sri Lankan matrimony market**, this system balances cultural reverence, family trust, and modern usability. It serves both young urban professionals and older parents/guardians who frequently browse profiles, compare biodata, and verify family details on desktop and mobile.

* **Aesthetic:** Warm Heritage (celebratory, respectful, and high-trust).
* **Base Stack:** Tailwind CSS + Shadcn UI (Radix primitives for accessible multi-step forms and modals).
* **Multilingual Readiness:** Built to seamlessly support English alongside **Sinhala (`සිංහල`)** and **Tamil (`தமிழ்`)** scripts without clipping ascenders or descenders.

---

## 2. Color Palette (Light & Dark Mode)

The palette pairs warm paper-like neutrals with celebratory deep maroon and antique gold. Green is strictly reserved for trust and verification signals.

### Semantic Token Matrix

| Token Role | Light Mode (`:root`) | Dark Mode (`.dark`) | Usage Guidelines |
| :--- | :--- | :--- | :--- |
| **Background (`--background`)** | `#FAF7F2` (Warm Ivory) | `#141110` (Deep Espresso) | Primary page canvas; eliminates harsh glare during long profile sessions. |
| **Surface / Card (`--card`)** | `#FFFFFF` (Crisp White) | `#1F1A18` (Warm Charcoal) | Profile cards, biodata containers, and modal surfaces. |
| **Elevated Surface (`--popover`)** | `#F3EDE4` (Soft Sand) | `#2A2320` (Muted Umber) | Dropdowns, filter drawers, and sticky headers. |
| **Border / Divider (`--border`)** | `#E6DFD5` (Warm Taupe) | `#362E2A` (Warm Slate) | Separators between biodata sections (Family, Education, Horoscope). |
| **Primary Brand (`--primary`)** | `#8B1E3F` (Royal Maroon) | `#D95B7A` (Warm Rose Crimson) | High-intent CTAs (*"Send Interest"*, *"Connect"*, *"Shortlist"*). |
| **Primary Hover** | `#6E1530` (Deep Wine) | `#E57591` (Soft Crimson) | Hover and active press states for primary buttons. |
| **Secondary Accent (`--secondary`)** | `#C59B27` (Antique Gold) | `#E0B84C` (Luminous Gold) | *"Premium Member"* badges, featured profile borders, celebratory highlights. |
| **Primary Text (`--foreground`)** | `#1F1D1B` (Charcoal Ink) | `#F5F0EB` (Warm Alabaster) | Headings, candidate names, and core biodata values (WCAG AAA contrast). |
| **Muted Text (`--muted-foreground`)** | `#5C554E` (Warm Gray) | `#A89F96` (Sandstone Gray) | Field labels (*"Height"*, *"District"*, *"Profession"*), timestamps. |
| **Verified / Trust (`--accent`)** | `#1E7E48` on `#E8F5EE` | `#4ADE80` on `#132E1E` | Strictly for *"NIC / ID Verified"*, *"Phone Verified"*, and *"Mutual Match"* badges. |
| **Destructive / Error (`--destructive`)** | `#C92A2A` | `#F87171` | Form validation alerts, block/report profile actions. |

### Color Usage Guardrails
1. **Reserve Green for Safety:** Never use green for primary CTAs or decorative banners so users instinctively associate green exclusively with verified identities.
2. **Gold is Non-Textual:** Use Antique Gold (`#C59B27` / `#E0B84C`) for borders, icons, and badge fills—never for small body copy, as contrast against light backgrounds is insufficient.
3. **Avoid Pure Black (`#000000`):** Dark mode uses warm espresso (`#141110`) to prevent eye fatigue and halation for older users.

---

## 3. Typography & Hierarchy

Sri Lankan matrimony platforms require generous sizing for older relatives alongside script-safe line heights so Sinhala and Tamil vowel modifiers (*ispilla*, *kombuva*, Tamil diacritics) never clip.

### Font Family Stack
* **Brand Moments (`--font-serif`):** `Playfair Display` (fallback: `Georgia`, serif)
  * *Why:* Adds editorial elegance and ceremonial warmth to candidate names, hero headlines, and the match result.
  * *Where:* only the landing hero, people's names, the match verdict, and the assistant greeting. Not navigation or section titles.
* **Headings, UI & Body Copy (`--font-sans`):** `Plus Jakarta Sans` (fallback: `Inter`, system-ui, sans-serif)
  * *Why:* High x-height and open counters make dense biodata tables (age, height, education, district, religion) effortless to scan. Screen and section titles use it in Bold, as professional social apps (Instagram, TikTok, Claude) set their navigation titles in their interface font.
* **Local Script Fallbacks:**
  * **Sinhala:** `Noto Sans Sinhala` (with `Noto Serif Sinhala` inside serif text)
  * **Tamil:** `Noto Sans Tamil` (with `Noto Serif Tamil` inside serif text)

### Type Scale & Hierarchy

| Level | Role | Font Family | Size (Desktop / Mobile) | Weight | Line Height | Letter Spacing |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| **Display** | Landing Hero, Assistant Greeting | `Playfair Display` | `44px` / `32px` | `700` (Bold) | `1.20` | `-0.02em` |
| **Name** | Profile Name | `Playfair Display` | `32px` / `26px` | `600` (SemiBold) | `1.25` | `-0.01em` |
| **Verdict** | Match Result ("Strong match") | `Playfair Display` | `24px` / `20px` | `600` (SemiBold) | `1.30` | `0em` |
| **H1** | Page / Screen Title | `Plus Jakarta Sans` | `32px` / `26px` | `700` (Bold) | `1.25` | `-0.01em` |
| **H2** | Section / Sheet Header | `Plus Jakarta Sans` | `24px` / `20px` | `700` (Bold) | `1.30` | `-0.005em` |
| **H3** | Card Title / Sub-section | `Plus Jakarta Sans` | `18px` / `17px` | `600` (SemiBold) | `1.40` | `0em` |
| **Body Large** | Candidate Bio / About Me | `Plus Jakarta Sans` | `17px` / `16px` | `400` (Regular) | `1.65` | `0em` |
| **Body Base** | Standard UI & Biodata Values | `Plus Jakarta Sans` | `16px` / `16px` | `400` (Regular) | `1.55` | `0em` |
| **Label / Meta** | Field Labels (*"Religion"*, *"Age"*) | `Plus Jakarta Sans` | `14px` / `14px` | `500` (Medium) | `1.45` | `0.01em` |
| **Badge / Pill** | Verification & Match Tags | `Plus Jakarta Sans` | `12px` / `12px` | `600` (SemiBold) | `1.20` | `0.04em` (Uppercase) |

### Typography Rules for Multilingual & Older Users
* **16px Minimum Body Floor:** Never drop core readable text below `16px` (`1rem`). Parents browsing on mobile devices struggle with `13px–14px` biodata text.
* **Sinhala & Tamil Line-Height Override:** When rendering Sinhala (`lang="si"`) or Tamil (`lang="ta"`), increase body line-height to `1.75` to accommodate tall ascenders and stacked ligatures.
* **Tabular Numbers (`font-variant-numeric: tabular-nums`):** Apply tabular numerals to ages, heights (`5' 6"`), birth years, and match percentages so profile cards align cleanly in grid views.
* **Lining Figures in Serif (`font-variant-numeric: lining-nums`):** Playfair Display defaults to old-style figures (3, 4, 5, 7, 9 drop below the baseline). Always switch numbers set in Playfair to lining figures.

---

## 4. CSS Variables Implementation (`globals.css`)

```css
@layer base {
  :root {
    --font-serif: "Playfair Display", Georgia, serif;
    --font-sans: "Plus Jakarta Sans", "Noto Sans Sinhala", "Noto Sans Tamil", system-ui, sans-serif;

    --background: 36 33% 97%;          /* #FAF7F2 Warm Ivory */
    --foreground: 30 7% 11%;           /* #1F1D1B Charcoal Ink */
    --card: 0 0% 100%;                 /* #FFFFFF Crisp White */
    --card-foreground: 30 7% 11%;
    --popover: 36 33% 92%;             /* #F3EDE4 Soft Sand */
    --popover-foreground: 30 7% 11%;
    --primary: 342 64% 33%;            /* #8B1E3F Royal Maroon */
    --primary-foreground: 0 0% 98%;
    --secondary: 44 67% 46%;           /* #C59B27 Antique Gold */
    --secondary-foreground: 30 7% 11%;
    --muted: 36 24% 91%;
    --muted-foreground: 30 8% 34%;     /* #5C554E Warm Gray */
    --accent: 146 61% 31%;             /* #1E7E48 Trust Green */
    --accent-foreground: 0 0% 100%;
    --destructive: 0 65% 48%;          /* #C92A2A Alert Red */
    --destructive-foreground: 0 0% 98%;
    --border: 35 23% 87%;              /* #E6DFD5 Warm Taupe */
    --input: 35 23% 87%;
    --ring: 342 64% 33%;
    --radius: 0.75rem;
  }

  .dark {
    --background: 15 11% 7%;           /* #141110 Deep Espresso */
    --foreground: 30 29% 94%;          /* #F5F0EB Warm Alabaster */
    --card: 17 13% 11%;                /* #1F1A18 Warm Charcoal */
    --card-foreground: 30 29% 94%;
    --popover: 18 14% 15%;             /* #2A2320 Muted Umber */
    --popover-foreground: 30 29% 94%;
    --primary: 345 63% 60%;            /* #D95B7A Warm Rose Crimson */
    --primary-foreground: 15 11% 7%;
    --secondary: 44 70% 59%;           /* #E0B84C Luminous Gold */
    --secondary-foreground: 15 11% 7%;
    --muted: 18 12% 18%;
    --muted-foreground: 30 10% 63%;    /* #A89F96 Sandstone Gray */
    --accent: 142 69% 58%;             /* #4ADE80 Bright Trust Green */
    --accent-foreground: 144 41% 13%;
    --destructive: 0 91% 71%;          /* #F87171 Soft Alert Red */
    --destructive-foreground: 15 11% 7%;
    --border: 20 13% 19%;              /* #362E2A Warm Slate */
    --input: 20 13% 19%;
    --ring: 345 63% 60%;
  }
}
```
