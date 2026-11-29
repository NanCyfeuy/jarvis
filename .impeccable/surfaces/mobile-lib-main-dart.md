---
version: 1
slug: "mobile-lib-main-dart"
primary_target: "mobile/lib/main.dart"
related_targets: []
---

# Surface Brief — JARVIS Android Mobile Client (Phase 1)

- **Scope:** Auth/Server Gate + 4-Tab Android Command Center (`Home`, `Chat`, `Tasks`, `Profile`) at `390×844` and `360×800` (Flutter Material 3).
- **Visitor Mode:** Operate.
- **Audience & Job:** Self-hosters and daily personal users triaging today's workload, approving/undoing autonomous AI actions, chatting over SSE, managing reminders/tasks, and curating personal memory & BYOK keys.
- **Dual-Mode Commitment:** Identical component architecture, Material 3 typography (`Roboto` + tabular numerals), spacing, and radii (`12–16dp`) across Dark (`Graphite Folio`) and Light (`Pocket Field Ledger`); only color tokens switch via `ThemeExtension` and FigCraft Variable Modes (`Dark`/`Light`).

## Direction contract

- **THESIS:** A calm, high-contrast personal AI operating layer where human-in-the-loop autonomy (Level 3 Approval Cards and Level 4 Executed + Undo strips) is first-class operational UI, refusing both neon-glow dark AI chat wrappers and bare unstyled Material starter templates.
- **OWN-WORLD:** Dual-mode Material 3 token system sharing one layout grammar: **Dark (`Graphite Folio`)** pairs matte slate steps (`#121519` canvas, `#1B2027` surface, `#222933` raised, `#EDEBE4` parchment ink) with oxidized copper (`#D4814A`) primary actions, eucalyptus teal (`#4FB29B`) executed/undoable confirmations, and muted vermilion (`#E05252`) Level 3 gates; **Light (`Pocket Field Ledger`)** pairs warm alabaster (`#F6F4EF` canvas, `#FFFFFF` surface, `#EFECE4` raised, `#191E24` slate ink) with deep pine (`#256B52`) primary/executed ink and vermilion (`#C93B2B`) Level 3 gates, all separated by crisp 1dp borders and tonal elevation without drop shadows.
- **STORY:** Within two seconds of opening JARVIS, the user sees connection & active LLM slot status, resolves any pending Level 3 approval (Approve, Edit, or Reject), undoes any Level 4 action in one tap, scans today's tasks and 48h local reminders, or jumps directly into streaming chat.
- **FIRST VIEWPORT:** At `390×844`, top app bar (`JARVIS`, date + server status, active `smart` slot pill) -> 48dp quick-chat capture pill -> elevated full-border Level 3 Approval Card (`Approve` / `Edit` / `Reject`, 48dp touch rows) -> compact Level 4 Executed + `Undo` strip -> Today's Tasks ruled list with overdue count and tabular due times -> Upcoming 48h Reminders list -> docked 4-destination Material 3 NavigationBar (`Home`, `Chat`, `Tasks`, `Profile`) with crisp 24dp vector icons.
- **FORM:** Grounded candidate #4 (`Graphite Folio`) paired with grounded candidate #1 (`Pocket Field Ledger`) as its first-class Material 3 Light counterpart, raised by color quarantine, stepped tonal elevation, proof-first opening, and active-card salience; `seed:e4dd6ac9b2ac5d4e`.
- **FINISH:** unreviewed and undocumented is unfinished; this build ends with the finish review, the verdict, DESIGN.md, and every shipping raster carrying its provenance
