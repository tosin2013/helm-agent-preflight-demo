---
name: helm-agent-preflight-demo
colors:
  bg: "#1a2234"
  surface: "#202b3d"
  code: "#131c2d"
  accent: "#38bdf8"
  accent-dim: "#0ea5c9"
  pass: "#4ade80"
  pass-bg: "rgba(74,222,128,0.09)"
  block: "#fb7185"
  block-bg: "rgba(251,113,133,0.09)"
  warn: "#fbbf24"
  warn-bg: "rgba(251,191,36,0.09)"
  text: "#cbd5e1"
  text-muted: "#64748b"
  border: "#2a3a55"
  border-soft: "#1f2f47"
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
    lineHeight: "1.6"
rounded:
  sm: 3px
  md: 5px
spacing:
  xs: 4px
  sm: 8px
  md: 16px
  lg: 24px
---

## Overview

A documentation site for a Helm security qualification tool used across the
CNCF ecosystem and OpenShift/GitOps environments. Vendor-neutral by design —
no single organization's brand language. The site's primary job is letting a
practitioner follow a walkthrough and run commands successfully.

## Colors

The palette centers on a dark navy (`#1a2234`) rather than near-black. Navy
reads as infrastructure — servers, pipelines, cluster dashboards — without
feeling like a generic dark mode. It is easier on the eyes than pure black
backgrounds for long documentation reading sessions.

- **bg (`#1a2234`):** Page background. Cool dark navy, the resting state of
  the UI. Not pure black — that creates too much contrast fatigue for doc
  reading.
- **surface (`#202b3d`):** Navigation panels, raised surfaces, table headers.
  Slightly lighter than bg to establish visual hierarchy.
- **code (`#131c2d`):** Code block background. The darkest zone — code is
  where the terminal lives.
- **accent (`#38bdf8`):** Sky blue. Chosen because it reads as cloud, is
  widely used in cloud-native tooling (Cloudflare, Vercel, Tailwind), and is
  not specifically the CNCF blue (`#0086FF`) or Red Hat red. Interactive
  elements, links, current-page indicator.
- **pass (`#4ade80`):** Unambiguous green for PASS verdict states.
- **block (`#fb7185`):** Clear red-pink for BLOCK verdict states. Visually
  distinct from Red Hat's #EE0000 and from the accent.
- **text (`#cbd5e1`):** Body text. Soft blue-grey slate, not harsh white.
  Chosen for WCAG AA compliance on `#1a2234` with comfortable contrast.
- **text-muted (`#64748b`):** Secondary labels, breadcrumbs, timestamps.

## Typography

IBM Plex Sans and IBM Plex Mono — both OFL-licensed. They carry engineering
precision without belonging to any cloud vendor. Used across a wide range of
open-source developer tooling. No third font for display text: weight and
size hierarchy do the work instead.

Body text should not exceed 68–72 characters per line. Code blocks break
this limit by design — they are primary content, not prose.

## Layout

The navbar is a minimal wordmark + GitHub link. It is not a marketing site
nav. No "Home, Products, Services, Download" structure. The left side shows
the tool name; the right side shows the GitHub source link. The left-side
panel is Antora's component nav — that is the primary wayfinding surface.

Verdict states (PASS, BLOCK) are the visual centrepiece of the content.
Admonition blocks map tip → PASS and caution → BLOCK so the documentation's
structural callouts speak the same language as the tool's output.

## Accessibility

- All text/bg pairs target WCAG AA (4.5:1 for body, 3:1 for large text).
- Focus rings use the accent color at 2px offset.
- `prefers-reduced-motion` strips all transitions.
- Scrollbar is styled but non-intrusive.
