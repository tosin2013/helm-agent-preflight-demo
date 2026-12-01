---
name: helm-agent-preflight-demo
mascot: Pandion the Osprey
colors:
  ocean:      "#082033"
  deep:       "#0C2840"
  wing:       "#1A3852"
  eye:        "#C97B0A"
  eye-dim:    "#A36208"
  chest:      "#E2EAF2"
  sky:        "#789BB8"
  pass:       "#2DA870"
  block:      "#C94040"
typography:
  body:
    fontFamily: IBM Plex Sans
    fontSize: 15px
    lineHeight: "1.65"
    weight: 400
  heading:
    fontFamily: IBM Plex Sans
    weight: 600
  mono:
    fontFamily: IBM Plex Mono
    fontSize: 0.83em
rounded:
  sm: 3px
  md: 5px
---

## Mascot — Pandion the Osprey

The osprey (*Pandion haliaetus*) is the only hawk that hovers, assesses, and makes
an explicit go/no-go decision before each strike. It doesn't dive unless conditions
are right. That is exactly what `helm preflight upgrade` does.

- **Helm** (nautical) → ospreys hunt over water. The cluster is the water below.
- **Preflight** (aviation) → the hover before the strike is a literal preflight check.
- **Agent** (inspector) → the osprey's dark facial mask looks like an inspector's badge.

Logo mark: osprey head in profile inside a flat-top hexagon. The amber eye is the
focal point. A partial helm wheel in sky-blue appears at the bottom. File: `logo.svg`.

## Colors

Tokens are derived directly from osprey coloration. Every hex value maps to a
visible feature of the bird.

- **ocean `#082033`** — the deep water below, the deployment surface. Main background.
- **deep `#0C2840`** — the water in the shade. Sidebar and navbar.
- **wing `#1A3852`** — the osprey's dark dorsal feathers. Raised surfaces, table headers.
- **eye `#C97B0A`** — the amber iris, the focal point of every osprey. Primary accent:
  links, active nav indicator, CTA buttons. Warm against the cool ocean blues — this
  contrast is specific to the subject and absent from other CNCF project palettes.
- **chest `#E2EAF2`** — the white chest plumage. Primary text.
- **sky `#789BB8`** — the pale sky. Secondary and muted text, nav group headings.
- **pass `#2DA870`** — ocean-teal (what the osprey catches). PASS verdict state.
- **block `#C94040`** — danger red. BLOCK verdict state.

## Token → function mapping

| Token | Hex | Used for |
|-------|-----|---------|
| ocean | #082033 | Page background |
| deep | #0C2840 | Sidebar, navbar |
| wing | #1A3852 | Table headers, code block bg, nav active bg |
| eye | #C97B0A | Links, active nav border, CTA fill, focus ring |
| chest | #E2EAF2 | Body text, headings |
| sky | #789BB8 | Muted text, nav group headings, secondary |
| pass | #2DA870 | PASS admonition border and icon |
| block | #C94040 | BLOCK admonition border and icon |

## Accessibility

- chest `#E2EAF2` on ocean `#082033`: ~12:1 (exceeds WCAG AAA)
- eye `#C97B0A` on ocean `#082033`: ~5.8:1 (passes WCAG AA)
- sky `#789BB8` on ocean `#082033`: ~4.6:1 (passes WCAG AA for large text)
- Active nav: chest `#E2EAF2` on wing tint `rgba(201,123,10,0.12)`: sufficient contrast
