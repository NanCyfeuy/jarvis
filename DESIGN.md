# JARVIS Mobile Design System (Android, Material 3)

## Overview
Calm, simple and in order: one surface colour on a quiet canvas, one blue for what can be touched, and small coloured circles or labels that say what a thing is. Light and dark share the same layout, spacing, shapes and type; only the colours differ.

- **Source of the values:** `mobile/lib/core/theme.dart` (`JarvisTokens`, `JarvisSpacing`, `JarvisRadii`, `JarvisHue`, `JarvisTheme`).
- **Shared components:** `mobile/lib/shared/widgets/app_ui.dart`.
- **Earlier design:** `docs/design/` and `.impeccable/design.json` describe the first version of the app and no longer match it.

## Colours

| Token | Dark | Light | Used for |
|---|---|---|---|
| `bgCanvas` | `#101218` | `#F3F5FA` | Background of every page |
| `bgSurface` | `#1B1E27` | `#FFFFFF` | Cards, the ask field, sheets |
| `bgSurfaceRaised` | `#262A36` | `#EDF0F7` | Secondary buttons, segments |
| `bgNav` | `#171A22` | `#FFFFFF` | Main menu |
| `bgInput` | `#12151C` | `#F3F5FA` | Text fields on a card |
| `borderSubtle` | `#2A2E3A` | `#E8EBF2` | Lines between rows |
| `borderStrong` | `#7F879A` | `#7C8498` | Open circles, outlined controls |
| `textPrimary` | `#E8EAF0` | `#1B1E27` | Titles and content |
| `textSecondary` | `#A7AEBF` | `#5C6373` | Card headings, details |
| `brandAccent` | `#A9C1FF` | `#2F62E0` | Main button, links, done marks, today |
| `brandAccentContainer` | `#2A3A66` | `#DFE8FD` | Selected menu entry, done days |
| `semanticDanger` | `#FFB4AB` | `#B3261E` | Late or nearly due, deleting |
| `semanticSuccess` | `#8FD8A6` | `#2B7A45` | Something was carried out |
| `semanticWarning` | `#FFB68A` | `#A84A0A` | Needs attention, not urgent |

`JarvisAccent` holds the main colours a user can choose in Settings: blue (default, shown above), violet, teal, green, orange and pink. Only the four `brand…` tokens change with it. Every pair has a contrast of at least 4.5; a test checks it.

`JarvisHue` (orange, blue, cyan, violet, green, grey, red) colours icons and labels by meaning, always as a strong foreground on a pale tint of itself. A course keeps its colour, because the colour comes from its name. Colour never carries a meaning alone: a label, a mark or a word says the same.

## Type
Roboto, in `sp`, so that the text size of the phone is respected. Two weights: regular and medium.

| Role | Size / weight | Used for |
|---|---|---|
| `headlineSmall` | 24 / 500 | Title of a page in the main menu |
| `titleLarge` | 20 / 500 | Title of a page above the menu, of a sheet |
| `titleSmall` | 14 / 500, secondary | Heading of a card |
| `bodyLarge` | 16 / 400 | Title of a row, text fields |
| `bodySmall` | 14 / 400, secondary | Details of a row |
| `labelLarge` | 15 / 500 | Buttons |
| `labelMedium` | 13 / 500 | Labels such as a course |
| `labelSmall` | 12 / 500 | Menu entries, weekdays |

Times, dates and amounts use tabular figures.

## Shape and space
- 16 dp at the sides of a page; 10–12 dp between cards; 16 dp inside a card.
- Radii: card 16, button 22, text field 12, label 8, sheet 28.
- No shadows, no border around a card, and no card inside a card. Rows of a card are divided by a thin line that starts at the text.
- Everything that can be touched is at least 48 × 48 dp. Pages fit 320 × 640 dp with text at 200 %; there, the trailing part of a row moves below its title.

## Pages
- **Main menu:** Today, Tasks, JARVIS, Habits, Money. Settings open from the round button on Today.
- **Today:** the ask field, what waits for permission, the schedule with classes and calendar events by time, the nearest tasks, to-dos, the workout of the day while it is not done, and the habits of the day. A card without content is left out.
- A page has one main action: a floating button on a list, or a wide button at the end of a form.
- **Tasks:** three tabs with an underline: Tasks, To-do, Reminders. Tasks are grouped by the chosen order; a row has the course in its own colour, the note, the deadline and the status. Filter pills open one sheet.
- **Class schedule** opens from the week behind the schedule of Today, or from the schedule itself while there are no classes. It has one card for each weekday, with *Today* on the present one; The page shows one semester: the one that runs, or else the next. Its first row says when the semester starts or ends and opens the list of semesters; an ended one looks quieter. A class is a line with a round cap icon, and its name is in the colour of the course; one that is over today turns grey. Touching a class opens its form, which warns about an overlap but allows it.
- **To-dos** are written in the field at the top of their tab. Every other thing is added with the round button at the bottom.
- **Habits:** two tabs with an underline: Habits, Workouts. Workouts start with the one of today and its wide button, then the week as seven circles (a check for trained, an icon for planned, a dash for rest), the other workouts and the latest trainings. A rest day says so and names the next workout.
- **Training:** one card for each exercise with target, last result, two steppers (`NumberStepper`, also typed) and a circle. Only marked exercises are stored, and changing a number marks. Progress is a list of bars with the numbers next to them.
- **Your week:** a week is chosen with the arrows or by touching its dates. One card holds a row each for tasks, workouts and habits with its number at the end; then the expenses with seven bars, of which the highest has the main colour, and the deadlines of the week after. What has no data is left out. The switch for the notification stands at the end of the page. Today shows a quiet row to the page on Sundays and Mondays.
- **Money:** four tabs with an underline: Summary, Transactions, Statistics, Wallets. The menu holds budgets, goals, recurring entries, categories and the export. One figure leads each page: what was spent, the total of the wallets, what is left of the budgets. Below the figure of the month a line adds up the spending by day over a grey line of the month before; touching a day reads it (`SpendingChart`). Lists are plain rows with the icon in the colour that the user gave to the category or the wallet (`ApiBubble`; `apiInk` moves that colour only as far as it needs to be seen). Wallets are grouped into everyday money, savings and investments. A name with an amount above a bar is a `MeterRow`: budgets, categories in the statistics, and wallets with a target, which turn green once it is reached. A budget of one wallet names it after the category (*Food · Bank*). Forms are a `SheetBody`: the amount is the large figure (`AmountInput`, with the separators of rupiah while typing), wallets are one line that moves sideways, and the button and what went wrong stay below the scrolling part, also above the keyboard.
- **Settings:** groups of rows (`ValueRow`) with an icon, a name and the current value. A row opens its own page (`SettingsPage`), or a sheet when there are only a few choices. Choices are stored at once; only forms have a save button, and they show their error inside the sheet.
- **AI model:** a list of services while none is connected, then one page with the way to the key page, the key field, a paste button and *Check and save*. Once connected: the state of the service on top, then model, test, key, service and disconnect as rows. The state says that the key works only after a test. A failed check says in one sentence what helps.
- **Backup:** the state of the copy outside the phone on top, orange without one or when it is older than a month. It never says that the data is safe. Below it the automatic backup with its rows, *Send a copy*, the stored files, and the note where they are and what an uninstall does.
- **Home screen widgets:** *Today*, *Next class* and *To-do*, drawn by Android from what the app wrote (`home_widget_snapshot.dart`). They have the card colours of the app in light and dark, after the phone, and the main colour on the microphone and on ticks. When there is little room, lower rows leave first. They show names and times only, never notes or money. Touching a line opens its page.
- **Circles** show and change a state: open, half (in progress), full (done). Finishing a task offers *Undo*.
- **Notices** (`NoticeCard`) say in one line what is wrong and hold the one button that fixes it. A failed part keeps what it showed before and can be loaded again on its own.
- **Approval cards** name the action and offer *Approve*, *Edit*, *Reject*.
- An empty page says what belongs there and how to add it.

## Icons
Lucide (`lucide_icons_flutter`), 20–24 dp, regular stroke. No emoji.

## Language
Indonesian by default and English in Settings. Every text of the app is written in both with `tr(english, indonesian)` from `mobile/lib/core/l10n.dart`; dates and times come from the helpers in the same file.
