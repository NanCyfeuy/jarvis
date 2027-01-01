# JARVIS Mobile Design System (Android, Material 3)

## Overview
Calm, exact and in order: neutral greys, large clear type, white space in place of boxes, and one blue for what can be touched. On every page one thing leads. Colour is kept for touch, the present, progress, and the dot or icon that says what a thing is. Light and dark share the same layout, spacing, shapes and type; only the colours differ.

- **Source of the values:** `mobile/lib/core/theme.dart` (`JarvisTokens`, `JarvisSpacing`, `JarvisRadii`, `JarvisHue`, `JarvisTheme`).
- **Shared components:** `mobile/lib/shared/widgets/app_ui.dart`.

## Colours

| Token | Dark | Light | Used for |
|---|---|---|---|
| `bgCanvas` | `#0C0D0E` | `#FFFFFF` | Background of every page |
| `bgSurface` | `#17181A` | `#F5F5F6` | Groups of settings and forms, the ask field |
| `bgSurfaceRaised` | `#242528` | `#EAEAED` | Secondary buttons, segments |
| `bgNav` | `#0C0D0E` | `#FFFFFF` | Main menu |
| `bgInput` | `#0F1011` | `#FFFFFF` | Text fields |
| `borderSubtle` | `#27282C` | `#E5E5E8` | Lines between rows |
| `borderStrong` | `#7F8189` | `#7D7F87` | Open circles, outlined controls |
| `textPrimary` | `#F2F2F3` | `#131416` | Titles and content |
| `textSecondary` | `#A5A7AF` | `#5B5D65` | Card headings, details |
| `brandAccent` | `#86A8FF` | `#2456E6` | Main button, links, done marks, today |
| `brandAccentContainer` | `#1D2B52` | `#E2E9FE` | Active filter, done days |
| `semanticDanger` | `#FF9F95` | `#B8231B` | Late or nearly due, deleting |
| `semanticSuccess` | `#86D7A0` | `#1F7340` | Something was carried out |
| `semanticWarning` | `#FFB37F` | `#9E4508` | Needs attention, not urgent |

`JarvisAccent` holds the main colours a user can choose in Settings: blue (default, shown above), violet, teal, green, orange and pink. Only the four `brand…` tokens change with it. Every pair has a contrast of at least 4.5; a test checks it.

`JarvisHue` (orange, blue, cyan, violet, green, grey, red) colours icons and labels by meaning, as a dot before a name (`HueTag`) or as a bare icon (`IconBubble`), without a tinted surface. A course keeps its colour, because the colour comes from its name. Colour never carries a meaning alone: a label, a mark or a word says the same.

## Type
Geist, bundled in `mobile/assets/fonts` (SIL Open Font License), so that every phone shows the same letters. Sizes in `sp`, so that the text size of the phone is respected; only titles that are large already, the menu and segments grow less.

| Role | Size / weight | Used for |
|---|---|---|
| `displaySmall` | 38 / 700 | The one large figure of a page |
| `headlineSmall` | 28 / 700 | Title of a page in the main menu |
| `titleLarge` | 19 / 600 | Title of a page above the menu, of a sheet |
| `titleMedium` | 16 / 600 | Tabs |
| `titleSmall` | 17 / 600 | Heading of a section |
| `bodyLarge` | 16 / 400 | Title of a row, text fields |
| `bodySmall` | 14 / 400, secondary | Details of a row |
| `labelLarge` | 15 / 500 | Buttons |
| `labelMedium` | 13 / 500 | Labels such as a course |
| `labelSmall` | 12 / 500 | Menu entries, weekdays |

Times, dates and amounts use tabular figures.

## Size
Everything is drawn at one scale that the user chooses: small 0.8, medium 0.88 (the default), large 1, very large 1.12. `DisplayScale` applies it above all pages, so sizes in the code are those of *large*. The text size of the phone counts on top of it.

## App icon
A J that is the nose and smile of a winking face: the J in `#2456E6`, the eyes in `#111214`, on `#F4F1EA`. Flat colours, the same in light and dark. Drawn in `ic_launcher_foreground.xml`; `JarvisMark` shows it inside the app.

`JarvisFace` holds the faces: the winking J (default), the same on `#111214` with eyes in `#FF6A3D`, a smile without a letter, and a bow tie on blue. All are drawn on 72 units with round line ends; a new face is one entry there. The home screen can show each of them: `ic_launcher*_foreground.xml` hold the same shapes, moved by 18 units, and a test compares them.

Notifications use white line icons, one for each kind.

## Shape and space
- 16 dp at the sides of a page; headings stand above their group.
- What people read is a plain list on the page itself (`AppCard(isPlain: true)`), divided by space. Settings, forms and single facts are filled groups with thin lines.
- Radii: group 16, button and text field 14, sheet 24.
- No shadows, no border around a group, and no group inside a group.
- Movement takes 150–250 ms, only shows a change of state, and is off when the phone asks for less movement.
- Everything that can be touched is at least 48 × 48 dp. Pages fit 320 × 640 dp with text at 200 %; there, the trailing part of a row moves below its title.

## Pages
- **Main menu:** Today, Tasks, JARVIS, Habits, Money. Settings open from the round button on Today, and the button beside it opens *All features*.
- **All features:** tiles of one size, four in a line and fewer with large text, in the groups Study, Money, Yourself and Results. It lists only what works. The table is `_features` in `jarvis_shell.dart`; a new feature is one entry there. A box that looks like the search field stands above the groups and leads to the search (`SearchBox`). The button at the top turns the tiles into switches with an eye: a hidden one has no surface and grey ink. Below the groups one quiet line says how many are hidden.
- **Today:** one sentence about the day, what waits for permission, the schedule with classes and calendar events by time, the nearest tasks, to-dos, the workout of the day while it is not done, and the habits of the day. A part without content is left out. The ask field stays at the bottom, within reach of the thumb.
- A page has one main action: a floating button on a list, which leaves while the list is scrolled down (`AddButton`), or a wide button at the end of a form.
- **Tasks:** three tabs with a short bar: Tasks, To-do, Reminders. Tasks are grouped by the chosen order; a row has the course in its own colour, the note, and the deadline; the circle says the status. Filter pills open one sheet.
- **Class schedule** opens from the week behind the schedule of Today, or from the schedule itself while there are no classes. It is a timetable (`TimetableRow`): each weekday is a list without a card, with the start above the end in one column, and *Today* on the present day. The page shows one semester: the one that runs, or else the next. Its first row says when the semester starts or ends and opens the list of semesters; an ended one looks quieter. A class has a dot in the colour of its course; one that is over today turns grey. Touching a class opens its form, which warns about an overlap but allows it.
- **Calendar:** a month with the chosen day, or seven days from today, in the same timetable. Classes have a dot, events a small calendar icon, which has the accent colour for the activities of the app. These open their form; an event of the connected calendar opens a sheet to read. One line below an activity says when it is not in Google Calendar yet. The round button asks for *Activity* or *Class* and starts at the chosen day. A line marks the present time, and what is over turns grey. A day without entries takes one line.
- **To-dos** are written in the field at the top of their tab. Every other thing is added with the round button at the bottom.
- **Habits:** two tabs with a short bar: Habits, Workouts. A thin ring around each day of the week shows how much of it was done (`ProgressRing`); days to come have none. A habit opens with its streak as the largest number, then the month, in which done days in a row join into one band. Workouts start with the one of today in the only card and its wide button, then the week as seven circles (a check for trained, an open ring for planned, a dot for rest), the other workouts and the latest trainings as lists. A rest day says so and names the next workout.
- **Training:** one card for each exercise with target, last result, two large steppers (`NumberStepper`, also typed) and a large circle. The bar on top shows how many exercises are done, and the save button stays at the bottom. Only marked exercises are stored, and changing a number marks. Progress is a list of bars with the numbers next to them.
- **Notes:** cards in two columns, one when the text is large, each with the dot and the name of its course, the title, a quiet beginning of the text, how many lines are ticked, and the first photo. Notes without a course are *Personal*, in violet. Pinned ones come first. Pills choose a course.
- **A note** is written in place, without a form or a save button: course and date, the title, the text with its headings, round marks for the lines to tick, then the photos. Pin, reminder and deletion stand at the top, *Summarize*, a heading, a new line to tick and the camera at the bottom. The heading button turns the line with the cursor into a heading and back. The cross of a line shows only while that line is written in.
- **Search:** the field stands in the top bar. Pills with counts choose one kind; all together show five of each. The words found are bold. A row has the icon of its kind, and a second line shows the place when the title does not have the word.
- **Debts and bills:** the difference between what comes back and what is owed is the lead, green when it is positive, with both sums below it. An open debt is a row with the first letter of the name, always in the same colour, what it was for and the day that counts: how long ago, or the promised day, in the warning colour once it has passed. What comes back is green with a plus, what is owed red with a minus. The last split bill shows how many have paid; paid debts lie on a page of their own. Splitting a bill says who carries what cannot be divided. Writing the money in a wallet is a switch that is off. Two buttons side by side are a `ButtonPair`, the main one at the end.
- **Subscriptions:** the cost of a month is the lead, that of a year stands below it. What is due within a week, or is late, lies in a card with its day in the warning colour and the pair *Skip* and *Paid*; the others are rows with the day and the period. *Worth a look* asks only about one that was not marked as used for 60 days, and says when it was, because the app knows of no other use. Paused ones come last. A message with *Undo* follows a payment and a skip.
- **Journal:** the open day is a question with five faces (emoji), from happy to hard, each with its name below it; the chosen one has a ring and a tint in the colour of the mood while the others fade, and a second touch takes it back. The text lies in a card without a button to save it. Below is the month as a `MonthGrid` with cells in a tint of the colour of the mood, with the number of the day and the face; a day with only a text has a dot. A touch opens that day in place. The last line says who gets to read the text.
- **Health:** one card for each part, whose head opens its list, or for water its goal. Sleep is violet: the length of the last night large, its times in the head and seven bars below. Water is cyan: one block for each glass of the goal, or a bar from 13 glasses on, with a button to add one and a small one to take it back; both answer at once. Weight is green in its icon and line only: the number, the change since about a month ago in plain grey words, and a line whose height stands for at least two kilograms, so that a small change looks small.
- **App lock:** the lock covers the whole app with the mark, one line that says what to do, and a round button of 112 px with a fingerprint, or with a lock where the phone has no fingerprint. A PIN shows as six dots above round keys; the sixth digit checks it, without a button. The message below the dots says what was wrong or counts the wait down. The last line says when it locks again.
- **Voice panel:** a voice button outside the app opens the quick voice sheet at the bottom of a see-through window, over a light scrim, at most 560 px wide. It has the same shape, colours, cards and buttons as in the app, plus *Open in* with the name of the assistant. The lock shows there without the mark. Where the height is short for the size of the text, the buttons scroll with the content, so that the reply and an approval come first. A finished reply closes it after 6 to 30 seconds, by its length; an open approval, a question, a problem, a finger on it, speech, listening for an answer or a screen reader keeps it open.
- **Chat:** chosen photos wait as thumbnails above the field, each with its own remove button, until the message is sent. The round button at the end is the microphone when the field is empty, otherwise send, and it takes the message back while a reply is made. Below a reply stand quiet icons: copy, listen, and try again for the last one. A long press on a message offers copy and edit. A button leads to the newest message after scrolling up.
- **Deleting a task with steps:** one dialog with three answers: cancel, delete and keep the steps, delete with the steps.
- **Spoken approval:** while an answer is awaited, the title says *Approve or reject?* with the microphone, in the sheet, the panel and the banner of the chat. The buttons of the card stay. Every tap ends the voice.
- **Flash cards:** the decks open with how many cards wait today as the largest number and the wide button to review them; then the decks as a list, with the colour of their course, and the switch of the reminder.
- **A review** shows one card that fills the page, under a thin bar with what is done today. The answer comes on a touch, below a line on the same card. Then four buttons of the same size say how well it was known, in red, orange, blue and green, each over the time after which the card comes back. With large text they stand in two rows. A card that was forgotten counts as done only once it was known.
- **Cards made by the AI** are fields from the start, each with a cross to leave it out, and the page says that nothing is stored yet.
- **Reminders:** one line for each thing that rings, on the days of the timetable, with a switch at its end. A repeating one stands once, at its next time, and says how it repeats. What will not ring has a crossed-out bell and says so in orange; the reason and the button that mends it stand in a card at the top. *Without a fixed time* holds the daily summary. `alarm_plan.dart` compares what the app wants with what the phone has planned.
- **Your week:** a week is chosen with the arrows or by touching its dates. The page starts with one sentence that says what was done, then a row each for tasks, workouts and habits with its number at the end; then the expenses with seven bars, of which the highest has the main colour, and the deadlines of the week after. What has no data is left out. The switch for the notification stands at the end of the page. Today shows a quiet row to the page on Sundays and Mondays.
- **Achievements:** the level stands in a large ring that shows the points on the way to the next one. Then the points of the week by what gave them, the badges three in a line, and what each thing is worth. A badge has the colour of its kind once it is earned and is grey with what is missing before; a touch shows its rule. A week without points says that the level stays. The settings lead to it too, also when its tile is hidden.
- **Statistics:** three periods, then one sentence that says what stands out, or that nothing does. Below it a card for each comparison: two bars, each with its name, its value and the number of its days, so that nothing depends on the colour. The first has the colour of what is counted, the other is grey. A share fills its bar at 100%; any other bar is measured by the longer one. The words name what goes together and never a cause. What has too few days stands at the end with how many there are of how many. The button at the bottom shows the message before it is sent.
- **Focus:** the time left is the largest figure, in a thick ring that empties (`ProgressRing`); a break has a green one. Four dots show the row of sessions. While a session runs, there are only three round buttons, with *Pause* as the large one. Between sessions, the page offers the next step with its task and course. *Study time* starts with the total, then bars (`BarColumns`, also used by *Your week*), courses and the last sessions; touching one of these lists its sessions, where one can be deleted.
- **Grades:** the average over all semesters leads the page, beside a line of the averages by semester. Then the target in one sentence, the courses of the latest semester with their letters in colour, and earlier semesters as rows. The simulation asks its question as the title, lists the parts with their scores, and shows a bar for each letter up to the first one that is safe. The colour of a letter follows its points, not its name: green above 3.5, blue above 2.5, orange from 2, red below. *Grade scale* has a line for each letter with its points and lowest score.
- **Money:** four tabs with a short bar: Summary, Transactions, Statistics, Wallets. The menu holds budgets, goals, recurring entries, categories and the export. One figure leads each page: what was spent, the total of the wallets, what is left of the budgets. Below the figure of the month a line adds up the spending by day over a grey line of the month before; touching a day reads it (`SpendingChart`). Lists are plain rows with the icon in the colour that the user gave to the category or the wallet (`ApiBubble`; `apiInk` moves that colour only as far as it needs to be seen). Wallets are grouped into everyday money, savings and investments. A name with an amount above a bar is a `MeterRow`: budgets, categories in the statistics, and wallets with a target, which turn green once it is reached. A budget of one wallet names it after the category (*Food · Bank*). Forms are a `SheetBody`: the amount is the large figure (`AmountInput`, with the separators of rupiah while typing), wallets are one line that moves sideways, and the button and what went wrong stay below the scrolling part, also above the keyboard.
- **Settings:** groups of rows (`ValueRow`) with an icon, a name and the current value. A row opens its own page (`SettingsPage`), or a sheet when there are only a few choices. Choices are stored at once; only forms have a save button, and they show their error inside the sheet.
- **AI model:** a list of services while none is connected, then one page with the way to the key page, the key field, a paste button and *Check and save*. Once connected: the state of the service on top, then model, test, key, service and disconnect as rows. The state says that the key works only after a test. A failed check says in one sentence what helps.
- **Notification sounds:** one row for each group; below the name what else rings with it, the sound in the main colour and, in orange, what the settings of the phone do otherwise. On the page of a group a round button before a sound plays it, a touch on the row chooses it, and a check marks the choice. A second card opens the page of the phone for each channel.
- **Backup:** the state of the copy outside the phone on top, orange without one or when it is older than a month. It never says that the data is safe. Below it the automatic backup with its rows, *Send a copy*, the stored files, and the note where they are and what an uninstall does.
- **Home screen widgets:** *Today*, *Next class* and *To-do*, drawn by Android from what the app wrote (`home_widget_snapshot.dart`). They have the card colours of the app in light and dark, after the phone, and the main colour on the microphone and on ticks. When there is little room, lower rows leave first. They show names and times only, never notes or money. Touching a line opens its page.
- **Circles** show and change a state: open, half (in progress), full (done). Finishing a task offers *Undo*.
- **Notices** (`NoticeCard`) say in one line what is wrong and hold the one button that fixes it. A failed part keeps what it showed before and can be loaded again on its own.
- **Approval cards** name the action and offer *Approve*, *Edit*, *Reject*.
- An empty page says what belongs there and how to add it.

## Icons
Lucide (`lucide_icons_flutter`), 20–24 dp, regular stroke. No emoji, except the five faces of the moods.

## Language
Indonesian by default and English in Settings. Every text of the app is written in both with `tr(english, indonesian)` from `mobile/lib/core/l10n.dart`; dates and times come from the helpers in the same file.
