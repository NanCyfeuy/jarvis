# JARVIS Mobile Design System (Phase 1 — Android Material 3)

## Overview
JARVIS uses a **Dual-Mode Material 3** design system with **one shared structural grammar** (identical layout, spacing, corner radii, typography scale, and touch targets) and **two color token modes** bound via FigCraft Variable Collection `JarvisTheme` (`Dark` / `Light`) and Flutter `JarvisTheme` (`ThemeData` + `ThemeExtension`):

- **Dark Mode — Graphite Folio:** Matte slate tonal ladder (`#121519` -> `#1B2027` -> `#232A34`) with warm parchment ink (`#EDEBE4`), oxidized copper (`#D4814A`) primary actions, eucalyptus teal (`#5BC2AA`) Level 4 executed/undoable confirmations, and muted vermilion (`#F06A6A`) Level 3 destructive/approval gates.
- **Light Mode — Pocket Field Ledger:** Warm alabaster canvas (`#F6F4EF`) with white ledger surfaces (`#FFFFFF`), deep slate ink (`#191E24`), deep pine (`#256B52`) primary/executed ink, and vermilion (`#B83223`) Level 3 approval gates.

## Source Design Files
- **FigCraft Master File:** `docs/design/jarvis-mobile-phase1.figcraft` (2 pages: `Dark - Graphite Folio`, `Light - Pocket Field Ledger`; 23 bound variables; 5 Android screens at `390x844`).
- **Reference Exports (`390x844` @2x PNG):**
  - Dark: `docs/design/png/dark/01-auth-setup-gate.png`, `02-home-command-center.png`, `03-chat-sse-stream.png`, `04-tasks-reminders.png`, `05-profile-memory-byok.png`
  - Light: `docs/design/png/light/01-auth-setup-gate.png`, `02-home-command-center.png`, `03-chat-sse-stream.png`, `04-tasks-reminders.png`, `05-profile-memory-byok.png`
- **Machine-Readable Tokens:** `.impeccable/design.json`

## Color Tokens (`JarvisTheme`)

| Token | Dark (`Graphite Folio`) | Light (`Pocket Field Ledger`) | Semantic Role |
|---|---|---|---|
| `bg/canvas` | `#121519` | `#F6F4EF` | Screen scaffold background |
| `bg/surface` | `#1B2027` | `#FFFFFF` | Primary cards, lists, form containers |
| `bg/surfaceRaised` | `#232A34` | `#EFECE4` | Secondary buttons, segmented tracks, tool pills |
| `bg/nav` | `#161A20` | `#EFECE4` | Material 3 bottom NavigationBar |
| `bg/input` | `#171C22` | `#FFFFFF` | Text fields and search inputs |
| `border/subtle` | `#272F3A` | `#DFDCD3` | 1dp card borders and list hairlines |
| `border/strong` | `#384352` | `#C7C2B4` | Focused inputs, outline buttons, active chips |
| `text/primary` | `#EDEBE4` | `#191E24` | Headings, body copy, active controls (≥ 13:1) |
| `text/secondary` | `#9FA9B6` | `#535C66` | Supporting metadata, subtitles (≥ 6.8:1) |
| `text/muted` | `#7C8796` | `#6B7480` | Completed items, timestamps, disabled rows |
| `brand/accent` | `#D4814A` | `#256B52` | Primary CTAs (`Approve`, `Send`, `+ New`, active switches) |
| `brand/onAccent` | `#121519` | `#FFFFFF` | Text/icons on `brand/accent` (≥ 6.3:1) |
| `brand/accentContainer` | `#33241B` | `#D7E8E0` | Active nav pill, user chat bubble, selected chips |
| `brand/onAccentContainer` | `#F1B48A` | `#1A4D3B` | Icons/labels inside `brand/accentContainer` |
| `semantic/success` | `#5BC2AA` | `#1E5C46` | Level 4 Executed + Undo, healthy server, local alarm sync |
| `semantic/successSurface` | `#162622` | `#E8F3EE` | Undo strips, sync banners, health pills |
| `semantic/successBorder` | `#2A5247` | `#B4D7C7` | 1dp border on success surfaces |
| `semantic/danger` | `#F06A6A` | `#B83223` | Level 3 destructive gates, `Reject`, overdue indicators |
| `semantic/dangerSurface` | `#2B181B` | `#FDF1F0` | Destructive badges, sign-out surface, overdue chips |
| `semantic/dangerBorder` | `#632A2F` | `#E6B4AE` | 1dp border on danger surfaces |
| `semantic/warning` | `#E5A54B` | `#9A5B0E` | Level 3 batch proposals, `HIGH` priority labels |
| `semantic/warningSurface` | `#292116` | `#FAF1E1` | Batch proposal badges |
| `semantic/warningBorder` | `#5C4422` | `#E3C89A` | 1dp border on batch approval cards |

## Typography & Numerals
- **Font Family:** `Roboto` (Android Material 3 native type scale, `sp` units so OS `font_scale` is honored).
- **Tabular Numerals (`fontFeatures: [FontFeature.tabularFigures()]`):** Mandatory on all timestamps (`09:39`, `14:00`), counts (`Tasks (5)`, `1 Overdue`), masked keys (`****8899`), and latency readouts.
- **Scale Roles:**
  - `headlineSmall` / Brand Header: `20–24sp`, Bold (`w700`), tracking `+0.4`
  - `titleMedium` / Card & Section Titles: `15–16sp`, Bold (`w700`)
  - `bodyMedium` / Primary Content & List Rows: `13–14sp`, Regular/Medium (`w400`/`w500`), line-height `1.4`
  - `bodySmall` / Metadata & Supporting Copy: `12sp`, Regular (`w400`), line-height `1.4`
  - `labelSmall` / Semantic Pills & Priority Tags: `10–11sp`, Bold (`w700`)

## Spacing, Radii, & Material 3 Constraints
- **Screen Horizontal Padding:** `16dp` (content), `20dp` (top app bars and auth gate).
- **Section & Card Rhythm:** `12dp` vertical gap between peer cards; `14dp` inner card padding; `10–12dp` list row vertical padding with `1dp` bottom hairlines (`border/subtle`).
- **Corner Radii:** `14dp` for cards/lists/quick-chat/inputs, `12dp` for secondary banners & primary CTAs, `10dp` for inline action buttons & segmented items, `6–8dp` for status pills & checkboxes, `999dp` (pill) strictly for nav active indicator (`56x30dp`) and compact metadata badges.
- **Elevation Policy:** Tonal surface steps + crisp `1dp` full borders (`border/subtle` or semantic border). Zero arbitrary drop shadows; zero one-sided vertical accent stripes on rounded cards; zero nested cards.
- **Touch Targets & Insets:** Minimum `48x48dp` interactive hit area (`42–48dp` visible button height with padded tap target, ≥ `8dp` gap), edge-to-edge `SafeArea` + keyboard IME insets, and standard Android predictive Back support.

## Component Rules
1. **Level 3 Approval Card:** `bg/surface` container with `1.2dp` semantic border (`semantic/danger` for destructive actions, `semantic/warningBorder` for batch/implicit proposals), status pill + timestamp header, action title + rationale, and a 3-button row: `Approve` (filled `brand/accent`), `Edit` (tonal `bg/surfaceRaised`), `Reject` (outlined `semantic/danger`).
2. **Level 4 Action Executed Strip:** `semantic/successSurface` container with `semantic/successBorder`, concise summary of the executed action, and a right-aligned `Undo` pill button.
3. **Material 3 NavigationBar (`74dp` + bottom inset):** 4 destinations (`Home`, `Chat`, `Tasks`, `Profile`), active pill `56x30dp` in `brand/accentContainer`, `20dp` vector icons with `1.8–2.0dp` stroke weight (never emoji or Unicode placeholders).
4. **Honest Empty/Error States:** Unconfigured LLM slots display explicit `LLM_NOT_CONFIGURED` recovery action linking directly to Profile -> AI Model Slots; SSE stream errors preserve unsent user input and show a clear inline retry banner.
