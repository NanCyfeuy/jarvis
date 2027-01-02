# Changelog

All notable changes to JARVIS are documented in this file.

## [Unreleased]

### Upgrading from 0.12.1
- **Server:** run the migrations up to `0032`. The app on the phone alone does this by itself.

### Added
- **Set marks and rest:** each set of a training has its own mark, and marking one starts a countdown with -15 s, +15 s and skip. The rest is 90 seconds unless you choose another, for all or for one exercise. **API:** `rest_seconds` on `/api/v1/exercises` (0 to 900, `null` for the usual rest).
- **Timer for holds:** every exercise counted in seconds has a timer with 3-2-1, pause, both sides, and an own length from its target.
- **Away from the app:** a running rest shows a quiet notification and rings at its end, with a sound of its own.
- **The timer stays with you:** rest and hold go on while you use other pages, with a small bar that leads back to the training.
- **Sound of the timer:** choose it on the settings page of the training, or as "Training timer" under Notification sounds.
- **Warm-up and cool-down:** a workout can have both, as timed moves that run one after another, with a ready list for the muscles it trains. The history ticks them, and the assistant can plan them.
- **Four layouts of a training:** List, Full screen, Active card and Classic, chosen with the timer icon.
- **Load:** an exercise can be body weight, weight or added weight, with kilograms in steps of 0.5. Body weight shows no kg anywhere.
- **Results per set:** each set keeps its own repetitions or seconds and load; touch the number under a set mark to change it. History, progress and "Last time" show them.
- **Records and summary:** a set that beats your best is marked. After saving, a summary shows the duration, sets, records and the difference to the last time; the history opens it too.
- **Swap for today:** replace an exercise in the running training without changing the workout (not in Classic).

### Changed
- Leaving a training no longer asks and loses nothing; it waits under "Continue". "Discard" throws it away.
- A training starts in the layout "Active card". "Classic" is the page as it was.
- An exercise in seconds starts with the number of its target, no longer with the time of last time.

### Fixed
- **Ticking a habit by voice or chat:** the assistant finds the habit by its name, and its card names it. It no longer makes a second habit of the same name, and says so when the habit is hidden from it.
- **Habits the assistant did not know:** a new habit is used in the chat unless you switch that off. Earlier habits stay as they are; the Habits page says how many are hidden and lets you allow all of them with one touch.

## [0.12.1] - 2027-01-02

### Added
- **More colours:** habits have six more (pink, yellow, lime, teal, indigo, brown) and one you mix yourself; wallets and categories can mix their own too. The assistant can set them on habits. **API:** `color` on `/api/v1/habits` takes the new names and `custom:<hue>:<strength>`.

### Changed
- **Home, habits:** one row that swipes sideways. A done habit keeps its symbol, tinted in its own colour (filled in the tiles), and seven dots show its week. A habit without a symbol shows a tick in its colour.
- **Home, spending:** a touch on a day tells what was spent on it, and the heading opens Money.
- **Home, day line:** a faint tint of the sky at the top follows the time of day.
- **Motion:** ticks fade in and are drawn, titles are struck through from left to right, only the changed digits of a count roll, a done habit grows once, and the blocks, ring, bars, dots and the line of now move when the page opens.
- **Finished tasks and to-dos** stay in their place on Home and in Plan until the page is opened again, pulled to refresh, or the app comes back.

## [0.12.0] - 2027-01-02

### Upgrading from 0.11.0
- **Server:** run the migrations `0026` to `0029`. The app on the phone alone does this by itself.

### Added
- **Share to JARVIS** (Android): text, links and up to five pictures from other apps can go into the chat field, a new note, a task or a to-do. Nothing is stored or sent before you choose.
- **Payments from screenshots:** a shared receipt, or a screenshot of a bank or an e-wallet, fills an entry with the amount, the direction, the other party and the time. You choose the wallet and the category, and an entry that looks the same on that day gives a warning. **API:** `money` in the answer of `POST /api/v1/vision/analyze`.
- **Notes, lists:** `1. ` and `- ` start a list that goes on with Enter and counts by itself. Lines go one level in by a drag on their mark. Ticked lines gather in a group that folds, or stay in their place if you prefer.
- **Notes, parts:** lines, headings and photos are moved by their grip, Backspace at the start of a line joins it to the one above, a removed line can be brought back, and photos have a place in the text with room to write around them.
- **Notes, look and order:** bold, italic and struck through words, a colour for a note, an archive, and a long press that selects several notes. **API:** `color`, `is_archived` and `archived` on `/api/v1/notes` (migration 0028).
- **Home** (the page that was Today): a ring shows how much of the day is done, and small bars what was spent in seven days. *Settings → Home page* puts the sections in your order, hides some of them, and chooses how much the app moves. Besides the list, the page can show tiles, or everything on one line in the order of the clock.
- **Symbols and colours:** habits, wallets and categories choose from 79 symbols in groups, with a search. A habit can have a colour of its own, and wallets and categories have six more. The assistant can choose them too. **API:** `color` on `/api/v1/habits` (migration 0029).
- **Your own goals:** *Achievements* takes goals such as 25 workouts or a habit on 30 days, counted from a date or from the beginning, with an optional deadline. They give no points. The assistant adds, changes and deletes them. **API:** `/api/v1/achievements/goals` (migration 0027).
- **Calendar of this phone** (Android): *Connected apps → Google Calendar* connects a calendar of the phone without a Google sign-in. Activities are written to it and changes made there come back. Android syncs it with Google, JARVIS asks for it while it is used once you allow the account, and the page says so when something keeps changes from arriving. The calendar page shows its other events and can change or delete them. **API:** `/api/v1/calendar/device` (migration 0026).
- **Your own colour:** *Settings → Colour → Your own* mixes the main colour from a hue and a strength, with a preview in light and dark. Every mix stays readable, and the home screen widgets follow it.

### Fixed
- **Bars with *Undo*** at the bottom go by themselves again instead of staying until they are touched.
- **Requests for permission** that were never answered close by themselves after three days, or as soon as they no longer matter: their time is over, a newer one took their place, or what they are about is gone or already done. Nothing is carried out, and the card says why.
- **Opening the app right after an update** no longer fails when Android ended the work in the background that had begun to unpack the server.
- **Notes:** Enter in a line to tick is a real Enter on the keyboard, letters typed right after it are kept, and a note that the assistant changed while the app was away is read again before you write on.
- **Focus by the assistant** takes the length you say, and its card says how long and for what.
- **A question in the chat** of the assistant no longer shows a red error mark.
- **Deleting a subscription** that has recorded payments asks whether they stay or are deleted too, so that the balance goes back. The assistant asks the same, and its undo brings them back. Deleting a debt says more clearly what happens to the balance. **API:** `delete_transactions` on `DELETE /api/v1/subscriptions/{id}`, and `payment_count` on a subscription.
- **New lines in the chat:** Enter of the keyboard makes a new line, and the round button sends. On a physical keyboard Enter sends and Shift+Enter makes a line.
- **Language you speak:** *Settings → Spoken replies* chooses what the microphone listens for, apart from the language of the app. While it listens, *ID* or *EN* switches it with one touch.

### Changed
- **One look:** chosen pills and days, the marks of events, the names of features and the charts of *Money* look the same on every page.
- **Plan** is the new name of the page with tasks, to-dos and reminders, so that *Tasks* means one thing only.
- **Words for everybody:** tasks, notes, focus and flash cards sort by *Category*, the Indonesian app calls the class schedule *Jadwal kelas* and its entries *Kelas*, grades name a *Mata pelajaran*, and no hint points at the class schedule while *Classes* is hidden.
- **Approval cards:** *Edit* is a real form. Wallets and categories are chosen from your lists, dates and times with pickers, and the steps of a task breakdown can be renamed, added and removed. Raw JSON is gone, and *Edit* only shows where there is something to correct.
- **The assistant asks first:** when you have several wallets and name none, or the category does not follow from your words, it asks in one question instead of guessing. It also knows which AI model answers.
- **API:** `payload_override` of an approval refuses a wallet that is not yours, and updates the wallet names and currency that belong to a changed wallet.
- **Small animations** show what an action did: a task with steps has a ring that fills by the steps that are done, a tick is drawn and the title fades, and the bars of budgets and savings goals move to their new value. They stay still when Android has animations turned off.
- **Notifications** of one kind are stacked together. An older one of a repeating reminder, habit, workout, class or routine leaves when the next one comes or after a day, and each tells when it was due (Android).
- **Focus sessions** and breaks show a silent notification with a countdown, also as a Live Update on Android 16 where the phone allows it.
- **Academic features** (classes, grades, flash cards) have a group of their own in *All features*, and one switch there hides them all.

## [0.11.0] - 2027-01-01

### Upgrading from 0.10.1
- **Server:** run the migrations `0023`, `0024` and `0025`. The app on the phone alone does this by itself.

### Added
- **Activities in the schedule:** the round button of the calendar adds an activity, such as a meeting or a training, or a class. An activity has a day or some days, times or *All day*, a place, a note, a reminder, and it can repeat every day, week, two weeks, month or year. It is stored in JARVIS and works offline. With Google sign-in it is also in Google Calendar: what was added offline goes there later, and changes made there come back. The search finds activities, a reminder opens its day, and the assistant adds, changes and deletes them, typed or spoken (`add_events`, `update_event`, `delete_item`). **API:** `/api/v1/events`.
- **Spoken conversation:** what is asked by voice is answered aloud, and what is typed stays silent. Before it changes something, the assistant says what it would do and hears *approve* or *reject*; the buttons stay. Deletions, mails and other risky actions need *approve* or *yes, delete*, and an unclear answer does nothing. Long replies are read in part, and a tap ends the voice. *Settings → Spoken replies* chooses when it speaks, the voice and the speed.
- **Cancelling a message:** while the assistant works on a reply, the send button becomes one that takes the message back into the field. Nothing is done after that; what was done before stays visible with its undo. **API:** `POST /api/v1/conversations/{id}/messages/{message_id}/stop`, and an optional `message_id` when a message or a photo is sent.
- **Photos in the chat:** up to five photos wait above the field until the message is sent, typed or spoken, and each can be removed. The model of the chat sees them and can use all of its tools; a change after a photo always needs approval. Photos stay in the conversation, open over the whole screen, and go along with later questions (migration 0025). **API:** `images` when a message is sent, and `GET /api/v1/conversations/{id}/images/{image_id}`.
- **Another try:** the last reply can be made again, and a message can be edited and sent again after a long press. The old pair stays until the new reply is there. What was done or proposed is never replaced. **API:** `replaces` when a message is sent.
- **Conversations:** they are grouped by age, found by title or content, and can be renamed. **API:** `q` on `GET /api/v1/conversations`, and `PATCH /api/v1/conversations/{id}`.
- **Chat:** replies can be copied, a button leads back to the newest message, and an empty chat offers questions.
- **Deleting a task with steps** asks whether the steps go too or stay as tasks of their own. The card of the assistant says which of the two it would do, and waits for approval. Before, the steps always stayed. **API:** `with_steps` on `DELETE /api/v1/tasks/{id}`.
- **Steps by the assistant:** it can make one main task with steps, add a step to a task, turn separate tasks into steps of one, and take a step out again, and put steps in another order. Steps show their deadline, and without an order of their own the nearest comes first. One card shows it all, and one undo takes it all back.
- **Faces for the moods** of the journal, on the question of the day, in the month, in the search and on the cards of the assistant.

### Changed
- A message whose reply failed before anything was done is not kept on the server; the app gives the words back.
- A message spoken in the chat is sent as soon as the user stops speaking.
- The field of the chat is empty as soon as a message is sent, and gets the words back when that fails.
- `GET /api/v1/calendar/events` answers `200` with the activities and a `warning_code` when the connected calendar cannot be reached, in place of an error.

### Fixed
- The assistant could offer to delete a task that was gone already; approving it only said so. A card now needs something that exists, and tasks can also be named by their title.
- The assistant did not know whether its earlier cards were approved or refused, and told of changes that it had not made.
- Cards of the chat name what they are about, such as *Delete task “Report”* in place of *Proposed delete_task*, and show what changes in a task.
- The assistant made steps again under shorter names, asked to approve what changed nothing, answered a question about a card with another card, offered to arrange steps when it was asked to delete some, and spoke of a card after a change had failed.
- Approved cards show what was done in words, in place of names such as `propose_task_breakdown`.
- A reminder that exists already is not made a second time when the assistant is only told *yes* or *setuju*.
- After a key of a hardware keyboard the whole app stood behind a light veil, which stayed until the app was closed.

## [0.10.1] - 2026-12-31

A small release for those who run their own server. Nothing changes for the app on the phone alone, and there is no migration.

### Added
- **Warning before signing in without encryption:** the app says so above the password when the address of a server starts with `http://` and lies outside this device, a home network or a private network, and again under *Account*.
- `SECURITY.md` tells how to report a vulnerability in private.

### Documentation
- The README starts with pictures and the installation. `docs/API.md` replaces `docs/PHASE1_SPEC.md`, the architecture describes the app as it is, and the drawings of the first version are gone.

### Fixed
- The state of the server on the sign-in page moves below its title when both do not fit, such as with large text on a small screen.

## [0.10.0] - 2026-12-31

JARVIS can now change nearly everything in the app, typed or spoken, also from a small panel over other apps. New are notes, flash cards, focus, grades, debts, subscriptions, health, a journal, statistics, achievements and an app lock.

### Upgrading from 0.9.0
- **Android:** install the new APK over the old one; the data stays, and the database is updated at the first start.
- **Server:** run the migrations `0014` to `0022`.

### Added
- **Voice panel:** the voice buttons on the home screen, in the quick settings, in the shortcuts of the icon and in the widget open a small panel over the app in front, also while JARVIS is closed. It listens at once, shows the reply with *Approve*, *Reject* and *Undo*, closes by itself when nothing is left to decide, and *Open in JARVIS* goes on with the same conversation. It asks for the app lock first. New reminders get their alarms at once.
- **Notifications open what they are about:** a reminder opens its task, note, debt or subscription, and the reminders under *Tasks* when it belongs to nothing; a habit opens the habits, a workout its training, and a class the schedule of its day. This also works after a snooze, when the app was closed, and for alarms that an earlier version set. When it was deleted meanwhile, the list opens and says so. A locked app is unlocked first, and what was touched before the sign-in is forgotten.
- **Notification sounds:** *Settings* gives tasks, habits and workouts, classes, focus, money and the summaries a sound each: the default of the phone, one of its own sounds, one of four that come with the app, or vibration only. The four can be heard first. Alarms that are set move to the new sound without a moment in which they are missing, and what is off or silent in the settings of the phone stays so. When a sound of the phone is gone, the default rings and the page says so. The choice belongs to this phone and is not in the backup. Nothing changes for who chooses nothing.
- **The assistant can do more, typed or spoken:** record a training or single exercises, plan, change and delete workouts; add, change and delete habits and classes, a whole timetable in one approval; change a transaction, with the old and the new value on the card; pause, resume and stop the focus; put off or change a reminder; correct a debt; change or delete a subscription; change or delete flash cards and decks; set the target of the average; and delete a grade, a journal entry, a night or a weight. When a name fits several things it asks which one is meant (`list_workouts`, `record_workout`, `create_workout`, `update_workout`, `create_habit`, `update_habit`, `add_classes`, `update_class`, `update_transaction`, `control_focus`, `update_reminder`, `update_debt`, `update_subscription`, `update_flash_cards`, `set_grade_target`, `delete_item`).
- **Statistics:** a page in *All features* puts days after at least seven hours of sleep, days with a workout and weekends next to the other days: tasks finished, days that ended well, spending, sleep, habits and focus, over 30 days, the semester or a year. A comparison needs seven days on both sides, shows how many there are, and says when the difference is not clear. It never claims a cause, and days without a record are left out. *Ask about this* shows the summary before it goes to the assistant.
- JARVIS can read these comparisons (`get_statistics`), without the mood unless the user speaks about it and without habits unless all of them are shared. **Statistics API:** `GET /api/v1/statistics`, without a migration.
- **App lock:** off by default; opens with the fingerprint or the lock of the phone, or with a PIN of six digits, and locks again at once or 1, 5 or 15 minutes after the app is left. Every start of the app is locked. The PIN is kept as a salted PBKDF2 hash; from the fifth wrong try on the next one waits 30 seconds up to an hour, by a clock that neither the settings of the phone nor closing the app changes. A forgotten PIN is replaced with the password of the account, or with the lock of the phone when the data is on it. Behind the lock reminders and backups go on, and what a notification, a widget or the voice button wanted opens after unlocking. The app is left out of the pictures of the recent apps. A separate switch hides the contents of notifications.
- **Health:** sleep from and to a time, also over midnight and in a night when the clock changes; glasses of water with a daily goal; and weight with a target that only the user sets. Each part works alone, and the words about weight are neutral. The assistant can read all three and write them down, with undo (`/api/v1/health-log`; `get_health`, `log_water`, `log_sleep`, `log_weight`). Migration `0022`.
- **Journal:** one entry a day with a mood out of five and a text, stored while it is written, and a month in the colours of the moods. The day shows how many habits and tasks were done on it. After at least ten days with and ten without a workout the page says so when the former end well more often. The text is private: the AI provider gets it only when the user speaks about the journal in the chat, and it is in no notification, widget or briefing (`/api/v1/journal`; `read_journal`, `write_journal`). Migration `0021`.
- **Subscriptions:** what comes back every day, week, month or year, with its next date, wallet and a reminder before it. Nothing is recorded by itself: *Paid* writes the transaction once, *Skip* goes on to the next date, and both can be undone. The totals per month and per year convert every period to a year of 12 months or 365 days; paused ones do not count. A recurring expense can become one, and is then no longer recorded automatically. After 60 days without the mark *Still used* the page asks whether it is still needed (`/api/v1/subscriptions`; `list_subscriptions`, `create_subscription`, `mark_subscription`). Migration `0020`.
- **Debts and bills:** who owes whom, with a note, the day, a promised day and its reminder, and payments in parts. A bill is split evenly or by amounts that add up to it; what cannot be divided is carried by the user, who paid. The money is recorded in a wallet only when that is switched on, and never counts as income or spending. Deleting asks what happens with those transactions. JARVIS sends nobody a message (`/api/v1/debts`; `list_debts`, `create_debt`, `record_debt_payment`, `split_bill`, `delete_debt`). Migration `0019`.
- **Reminders:** a page in *All features* lists everything that will ring on this phone, by day: tasks, notes, debts, subscriptions, habits, classes, workouts, routines, focus and the summaries. It compares what should ring with what the phone has really planned, and says which reminders are not set, and why. A touch opens the item; the switch turns its reminder off in the item itself.
- **Flash cards:** decks, free or for a course, with questions and answers. *Forgot*, *Hard*, *Good* and *Easy* show when a card comes back, by the FSRS-6 schedule. Everything but the AI works without a connection. A reminder can be switched on; it says how many cards wait and never what is on them.
- **Flash cards from a note:** the AI model makes them when it is asked to, and only what is left after the user has checked them is stored.
- JARVIS can list decks, read the cards of one and add cards after approval (`list_card_decks`, `read_card_deck`, `add_cards`). A card is sent to an AI provider only when a question needs it.
- **Flash cards API:** `/api/v1/cards`. Migration `0017` adds decks, cards and the time of their reminder.
- **Achievements:** a level, the points of the week and 18 badges. Points come from tasks finished by their deadline, days with every habit done, workouts, full hours of focus, and savings goals and target amounts of wallets that are reached; never from spending, weight, mood or sleep. They are computed from the data, so undone work gives its points back. A badge stays once it is earned. There are no notifications.
- JARVIS can read the level and the badges (`get_achievements`). What they say about habits is left out unless every habit is shared with it.
- **Achievements API:** `GET /api/v1/achievements`. Migration `0018` adds the badges that were earned.
- **A name for the assistant:** asked on the first page and changed in Settings, with what it calls the user and a relaxed, formal or short way of speaking. The app, its notifications, the widgets and the answers use the name; each is at most 24 characters and reaches the AI model as data. The choices are part of the backup, and an older backup still opens. Migration `0016` stores them, together with the look of the app, in the preferences (`assistant_name`, `user_address`, `speaking_style`, `look`).
- **Notes:** free or for a course, with a title, text, headings, lines to tick, photos, a pin and a reminder. What is written is stored on its own. *Summarize* asks the AI model, and only when it is touched. Photos are made smaller and are kept in the database, so the encrypted backup holds them; they are deleted with their note.
- **Search:** one field on the page *All features* over tasks, notes, flash cards, classes, grades, transactions, debts, subscriptions, habits, health and the journal, without a connection. The results are in groups with counts and open with one touch.
- **Notes for the assistant:** JARVIS can list and read notes, write one and add to one; deleting asks first (`list_notes`, `read_note`, `create_note`, `update_note`, `delete_note`). A note is sent to an AI provider only for a summary or when a question needs it.
- **Notes and search API:** `/api/v1/notes` and `/api/v1/search`. Migration `0015` adds notes, their photos and the note of a reminder.
- **All features:** a button at the top of Today opens one page with everything the app can do, in groups.
- **Hidden features:** the button at the top of *All features* chooses which of them that page shows. Nothing is deleted, and the other ways to a hidden feature stay.
- **Focus:** sessions of 25 minutes with breaks of 5 minutes, and 15 minutes after the fourth; the lengths can be changed. A session can belong to a task and a course. Its end rings also while the app is closed, and one that is stopped early counts the minutes that were done. *Study time* adds them up by week, month and semester, and by course; a finished session can be deleted there.
- **Grades:** the letters of each semester and the average weighted by credits. Earlier semesters need only their average and credits. A target says which average the next credits need, and says so when it cannot be reached. A course that is taken again counts once, with its best letter. The simulation of a course tells which score its open parts need for each letter. The letters, their points and their lowest scores can be changed to those of the university under *Grade scale*.
- JARVIS can say how long was studied and what the grades are, start a focus session, and store a grade after approval (`get_study_time`, `list_grades`, `start_focus`, `set_grade`).
- **Server:** migration `0014` adds focus sessions and grades.
- **Shortcut with its own name:** a button on the home screen that opens the app under any name, from Settings (Android 8 and later, where the home screen takes shortcuts).
- **Display size:** small, medium, large or very large, in Settings. It changes everything at once: text, icons, spaces and buttons.
- **Calendar by month:** the schedule opens as a month, with a dot for each class, event and task deadline, and the schedule of the touched day below. The list of seven days stays as a second view.
- **Face:** the sign on the first screens is one of four, in Settings: the winking J, the same at night, a smile without a letter, and a bow tie. The face and the colour are part of the backup.
- **Hidden amounts:** the eye at the top of Money shows dots in place of every amount on the money pages, in the overview and in the summary of the week, until it is touched again.
- **Icon on the home screen:** the same four faces, in Settings (Android). It changes when the app is left; widgets, reminders and shortcuts keep working.
- **App icon** of its own, a J that winks, also as a themed icon, and icons for each kind of notification.

### Changed
- The setting that reads replies aloud is kept when the app is closed, and is deleted with the other settings on signing out.
- When the AI model cannot be reached, the chat says to check the internet connection. The `error` event of a chat stream has a `reason`.
- **Deleting by the assistant always asks,** also where it was allowed to run at once, and the card says what is lost. The page *Permissions* no longer lists it as a choice.
- After the assistant has read a mail, a file, a page or an invitation, or has run a routine, every change in the same answer needs approval.
- The app is drawn smaller than before; *Large* is the size of 0.9.0.
- A reminder's notification has the reminder itself as its title, and the notification of the daily summary opens to its whole text.

### Fixed
- **One JARVIS among the recent apps:** the app could stand there twice after it was closed with the back button and opened another way, such as by voice and then by its icon.
- **Reminders by the assistant:** a time such as "in three minutes" is counted by JARVIS and not by the AI model, which could be some minutes off, and the card in the chat shows the time.
- **Memory:** what was approved in the chat appears on the page *Memory* at once, not only after a restart.
- **Memory:** a message that asks for a change, such as "I did three sets of push-ups today", is no longer proposed as something to remember for good, and the card says that it goes to *Memory*.
- **Chat:** what the assistant did stands there in plain words, not as `create_reminder`.
- **Reminders on phones that freeze apps:** an alarm that such a phone throws away while the app is in the background is shown two seconds later.
- **Voice from inside the app:** *Cancel*, *Close* and *Done* stay in the app.
- **Quick voice in the quick settings:** the button in Settings says when it is there already, instead of doing nothing.

## [0.9.0] - 2026-12-30

JARVIS becomes a planner for the whole day: habits, workouts, classes and to-dos beside tasks and money, in a new look, and in Indonesian.

### Upgrading from 0.8.0
- **Android:** install the new APK over the old one; the data stays, and the database is updated at the first start.
- **Server:** migration `0009` adds habits and new fields of a task, `0010` the weekly classes, `0011` workouts, exercises and trainings, `0012` semesters, and `0013` budgets of a wallet and targets of wallets.

### Added
- **Habits API:** habits with their days of the week, a reminder time, a mark per day, and the current and best streak. A habit is part of requests to an AI provider only when it is shared (`share_with_ai`).
- **Tasks API:** the kinds `task`, `todo` and `someday`, the date on which a task was given, and the time at which it was finished. `someday` items are left out of what the assistant is told by default.
- **Habits in the app:** a list for each day of the week, a month calendar in which earlier days can be marked, the current and best streak, chosen weekdays, and a reminder that stays quiet once the habit is done.
- **Workouts API:** workouts with their weekdays and a reminder time, exercises with a target that a workout can replace, and one training per workout and day. Trainings stay when a workout or an exercise is deleted. Workouts are never part of a request to an AI provider.
- **Workouts in the app:** a second part of Habits. A training is one list, filled with the numbers of the last time; entries that were not saved survive a closed app. It shows the week, the progress of each exercise, a reminder that stays quiet on a trained day, and the workout of the day on Today. An example plan can be added with one tap.
- **Indonesian:** the app is in Indonesian, with English as an option in Settings. Every page, message and notification follows the choice, and JARVIS answers in it too.
- **To-dos in the app:** a tab of its own for small things, written in one line, for today or for *Someday*. Finished ones leave the list the next day and stay in the history.
- **Task filters:** status, course, date given, and three orders. The app remembers the last choice. Search also finds finished tasks.
- **A page for each task** with its course, date given, deadline, priority, reminder, note and steps.
- **Class schedule:** the classes of the week are entered once, on one or more days, with a place, a note, a reminder up to an hour before, and the last day of the term. They appear on Today and in the week between the calendar events, also without a connected calendar. Their courses are offered in tasks, the daily summary counts them, and JARVIS can answer what classes a day has.
- **Semesters:** a semester has a name, a first and a last day, and a reminder that all its classes follow. Its classes can be entered long before it starts; they appear on its first day and stop after its last. Earlier semesters stay as an archive.
- **Automatic backup:** when JARVIS is opened and a daily, weekly or monthly backup is due, it writes an encrypted file to a folder chosen once, without a new permission. The newest five stay, and only files that this feature made are deleted. The password is kept in the secure storage of the app. A failure shows on the Backup page and as a notice.
- **Copies outside the phone:** Settings → Backup says whether a copy has ever left the phone and how old its data is, and *Send a copy* hands one to another app.
- **Budgets per wallet:** a budget counts all wallets or only one, for a category or for everything spent from it. JARVIS can set one on request (`set_budget` with `wallet`).
- **Targets for savings wallets:** a wallet can have an amount to reach and a day for it, and shows how far its balance is.
- **Spending by day:** the summary of Money shows how the spending of the month adds up, over the line of the month before, and says how much more or less it is by the same day. Touching a day reads it.
- **Your week:** a page that looks back at a week from Monday to Sunday: finished tasks, workouts against the plan, how regular the habits were, expenses by day, and the deadlines of the week after. Earlier weeks can be chosen. Today leads to it on Sundays and Mondays, Settings always, and a notification on Sunday at 17:00 can be switched on.
- **Weekly summary API:** `/api/v1/weekly-summary`, calculated from the stored data without an AI provider.
- **Classes API:** `/api/v1/classes`, `/api/v1/semesters`, and the read-only assistant tool `list_classes`.
- **Connecting an AI service in two steps:** choose Google, OpenAI, Anthropic or OpenRouter, paste a key, and JARVIS fills in the address and a model, tries the key with one small request and stores it. A wrong key, a used-up quota, a model that is not offered and a missing connection are told apart. The model, the key and the service can be changed later; every other setting stays available, also for a server of your own.
- **LLM test API:** `POST /api/v1/llm-configs/{slot}/test` accepts a configuration in its body and tries it without storing it, sends at most one request, and names the kind of failure in `reason`.
- **Widgets for the home screen:** *Today* (date, next class, nearest task, workout of the day, and a microphone that starts quick voice), *Next class*, and *To-do* with circles that can be ticked there. They stay right for 14 days without opening the app. A tick is stored on the phone and sent when the app runs.

### Changed
- **Tasks:** three states in one touch of the circle, coloured courses, and groups by deadline, with the tasks without a deadline last.
- **Reminders:** grouped by the day on which they ring; those that already rang come first, older ones are in the history. The reminders of habits are listed too.
- Finishing a task also finishes its reminder; reopening the task sets it again.
- **New look:** neutral colours with one blue, a bundled typeface (Geist), larger figures and headings, and lists without boxes, in light and dark. The button that adds something leaves while a list is scrolled down.
- Today opens with one sentence about the day, and the field to ask JARVIS is at the bottom of the page.
- Deleting a conversation asks first.
- The back button of the phone leads to Today first, and leaves the app from there.
- The first screen, the menu and the tabs stay readable with the largest text of the phone.
- **Today** replaces Home: ask or speak to JARVIS, what waits for permission, the schedule, the nearest tasks, to-dos and habits.
- **Menu:** Today, Tasks, JARVIS, Habits and Money. Settings open from the round button on Today; the daily summary, the money of the month and the routines are found there under *Summary and routines*.
- **Money:** a summary first, with the spending of the month, what is left of the budget, the budgets that need attention and the newest entries. Transactions, statistics and wallets are tabs below the title; budgets, goals, recurring entries, categories and the export are in the menu. Amounts are written the way the chosen language writes them.
- **Wallets, statistics and forms of Money:** wallets are listed like accounts, grouped into everyday money, savings and investments. In the statistics expense and income choose what the charts show, days and slices can be touched, and every category has a bar. The amount leads each form, rupiah get their separators while typing, and *Save* stays in reach above the keyboard.
- **Settings:** one row with its value for each setting, and a page of its own behind it: account, language, time zone, appearance, AI model, permissions, memory, suggestions, quick voice, backup, connected apps and activity. A change is stored at once, without a save button.
- **Colour:** the main colour of the app can be blue, violet, teal, green, orange or pink, in Settings.
- **Permissions** are switches: on means that JARVIS asks first.
- **Chat:** larger plain replies, one field with a photo button and a microphone that turns into the send button, and calm cards that say in plain words what JARVIS did or asks permission for. Chat and quick voice are in Indonesian too.
- Actions that JARVIS carried out are undone or edited in the chat, no longer on the first page.

### Fixed
- Chat with GPT-6 Luna and the GPT-5.6 models of OpenAI, which accept tools only while reasoning is off.
- The ready-made routines and the results of a routine are written in the chosen language.
- A screen reader says the name of a wallet or a budget first, and no longer the bare percent of its bar.
- The keyboard no longer rises again after closing a page, sheet or dialog that was opened over a text field.

## [0.8.0] - 2026-12-26

JARVIS can be used without opening the app: from a reminder's notification, and by voice. Reminders now also ring on phones that freeze apps in the background.

### Upgrading from 0.7.0
- **Android:** install the new APK over the old one and open JARVIS once, so that reminders are set again the new way.
- **Server:** no new migrations.

### Added
- **Reminder notifications:** *Done* and *Snooze 10 min* buttons that work without opening the app, also while it is closed.
- **Quick voice:** a button on the home screen and in the quick settings that opens JARVIS listening. It shows the reply with its approval cards, and can keep the words as a task when no language model can be reached. Add the buttons in Profile, or hold the app icon.

### Fixed
- Reminders and routine notifications did not ring on phones that freeze apps in the background, such as Infinix, until JARVIS was opened again. They are now set as alarm clocks, so Android shows its alarm icon while one is set.
- Opening the app, or a sync in the background, removed the notification of a reminder that had just rung and was still open.
- A message sent before the conversation had loaded disappeared from the chat until it was opened again.

## [0.7.0] - 2026-12-26

JARVIS can now run on the phone alone: no server, no account, and no internet connection needed. A server still works as before.

### Upgrading from 0.6.0
- **Android:** install the new APK over the old one. An app that uses a server keeps using it. 32-bit phones are no longer supported.
- **Server:** no new migrations.

### Added
- **On-device mode:** the Android app can keep all data on the phone and work without a server and without an internet connection. See `docs/ON_DEVICE.md`.
- **On-device mode, app closed:** reminders ring on time. A notification at the time of a routine opens the app, which runs it; a missed routine still runs once later on the same day. If the phone lets closed apps work, routines, recurring transactions, and the daily briefing also go on without opening it.
- **Backup:** one password-protected file with all data of the phone, saved to a folder or shared, and restored from the first screen or from Profile. `backend/scripts/make_backup.py` makes the same file from a SQLite server with one account.
- **Google on the phone:** sign-in with the user's own OAuth client, entered in Profile. Google sign-in uses PKCE, on servers too.

### Changed
- The Android app contains the backend and supports 64-bit ARM phones only. Build it with `mobile/tool/build_apk.py`.
- Android no longer copies the app's data to its cloud backup.

### Fixed
- A custom reminder time suggested after 23:00 was in the past, because the date was still today.

### Known limits
- Data on the phone stays on that phone; there is no sync. Make a backup and keep it somewhere else.
- When the app was fully closed, it takes about 4 seconds to open.
- Some phones stop closed apps to save battery. There a routine runs when its notification is tapped, and recurring transactions are recorded, with the right date, when the app is opened.
- Google sign-in on the phone is experimental: it has automated tests but was not yet tried against Google from a phone. Connections to language models from the phone have not been tried on a real phone either.

## [0.6.0] - 2026-12-25

A full Finance section, repeating reminders, a calendar week, and account management. The backend is now tested on PostgreSQL as well as SQLite.

### Upgrading from 0.5.0
- **Android:** the application ID changed from `dev.jarvis.jarvis_mobile` to `io.github.nancyfeuy.jarvis`, and releases are signed with a release key. Android sees a new app: install it, sign in, and uninstall the old one. Your data is on the server and stays there.
- **Server:** run `alembic upgrade head` (the Docker image does this on start). Migrations `0006` to `0008` put existing transactions into one wallet per currency. Back up the database first.
- **API:** `GET /api/v1/conversations/{id}` returns the newest messages and pages with `before` instead of `offset`.

### Added
- **Finance:** wallets and transfers, custom categories, statistics, a calendar, recurring transactions, CSV export, budgets, and savings goals, in a section of its own. The API is described in `docs/FINANCE_API.md`.
- **Reminders and tasks:** daily, weekly, and monthly repeats with one alarm per coming time; editing of every field, subtasks, and filters by status, priority, and project.
- **Calendar:** a week view with overlaps; repeating events, exceptions, and Outlook time zones in ICS feeds.
- **Chat:** conversations open at the newest message and load earlier ones; created tasks and reminders can be edited in place; a reopened conversation shows its actions again with Edit, Undo, Approve, and Reject.
- **Routines:** editing, days of the week, and run history.
- **Account:** change of password, username, and email; the whole audit log, page by page.
- **Tests:** the backend suite runs on PostgreSQL in CI, including an upgrade of a `0.5.0` database with data in it.

### Changed
- Each part of Home loads, fails, and retries on its own, and earlier data stays on screen when a reload fails.
- Finance loads wallets and categories at the same time, and Sign Out shows that it is waiting for the server.
- Network failures are told in a plain sentence instead of the exception text.

### Fixed
- A new account starts in the time zone of the phone instead of UTC, so its days, briefings, and routines follow the local clock. For an account made earlier, check the time zone in Profile.
- Built-in finance categories show their own icons.
- Reminders ring on time on Android 14 and later, where they could be up to an hour late.
- Requests no longer fail when they are sent on a connection that the server is closing.
- Dates outside the years 1 to 9999, unstorable text, and huge offsets are answered with `422` instead of `500`.
- `422` responses no longer repeat submitted values, which could contain passwords or API keys.
- The keyboard no longer opens by itself when returning to the chat, and the chat buttons have names for screen readers.

### Known limits
- An ICS rule that can never match, such as 30 February, takes about 12 seconds to read.

## [0.5.0] - 2026-12-24

Public open-source hardening & UX polish release: GitHub Actions CI, Chat Markdown & Voice language sync, Finance History with inline transaction editing, Assistant monthly transaction tool filtering, and production security hardening (async ICS SSRF guard, Vision rate limiting, and atomic multi-worker routine scheduler claiming).

### Added
- **GitHub Actions CI (`.github/workflows/ci.yml`):**
  - Automated backend (`ruff`, `alembic upgrade/check`, full `pytest`, `smoke_e2e.py`) and mobile (`flutter analyze`, full `flutter test`) verification on every push and pull request to `main`, plus CI status badge in `README.md`.
- **Production Security & Scale Hardening (`backend/`):**
  - Anti-SSRF guard on `ics_url` (`backend/app/core/url_safety.py`, `integration.py`, `calendar.py`) blocking loopback, RFC1918 private, link-local/metadata (`169.254.169.254`), IPv4-mapped IPv6, and unsafe redirect chains (max 3 hops) when `allow_private_ics_urls` is `False` (default outside `development`/`test`).
  - Non-blocking async DNS validation (`validate_ics_url_async`) offloading `socket.getaddrinfo` via `asyncio.to_thread` with a bounded thread-safe 30s TTL cache (`clear_dns_cache` helper; errors and empty results never cached).
  - Per-user sliding-window rate limiter (`SlidingWindowRateLimiter`) on `POST /api/v1/vision/analyze` returning HTTP `429 RATE_LIMIT_EXCEEDED` with `Retry-After` header before LLM calls (`jarvis_vision_rate_limit_per_minute`, default `10`).
  - Overlap `asyncio.Lock` in `routine_scheduler_loop` and atomic conditional `UPDATE` claim on `Routine.last_run_at` in `run_due_scheduled_routines` preventing duplicate scheduled executions across concurrent workers.
- **Chat Markdown, Voice Language Sync, & Finance History UX (`backend/`, `mobile/`):**
  - Zero-dependency `MarkdownMessageText` renderer in Chat assistant bubbles (`**bold**`, inline `` `code` ``, bullet lists) with graceful fallback for unpaired markers.
  - Automatic STT/TTS language synchronization in `JarvisShell` wired to `ProfileController.preferences?.language`.
  - Shared `currency_formatter.dart` utility (`formatMoney`, `formatFinanceNumber`) with non-finite guards reused across `home_screen.dart` and `action_cards.dart`.
  - Local-timezone `month` (`YYYY-MM`) filter on both `GET /api/v1/finance/transactions` and the `list_transactions` assistant tool (`tools.py`), reusing `_resolve_month_bounds`.
  - Mobile Finance `History` bottom sheet (`_FinanceHistorySheet`) with month navigation, type filters (`All`/`Expense`/`Income`), transaction deletion with confirmation, and inline transaction editing (`amount`, `category`) backed by `PATCH /api/v1/finance/transactions/{id}`.

### Fixed
- Guarded `WorkmanagerBackgroundSyncScheduler` with web/Linux-safe `isAndroidHost` check so Flutter tests run cleanly on Ubuntu GitHub Actions runners.
- Enforced strict rejection of explicitly supplied invalid `amount` / `category` arguments in `HomeController.updateTransaction` instead of silently dropping them.

### Verification
- Backend: `ruff check backend` clean, Alembic `0001 -> 0005` zero drift, `pytest backend/tests` (280 passed), `backend/scripts/smoke_e2e.py` (`SMOKE_E2E: PASS`).
- Mobile: `flutter analyze` clean (0 issues), `flutter test` (157 passed), physical Android E2E verified on Infinix NOTE 40 (`X6853`, Android 16, release APK `53.0 MB`).

## [0.4.1] - 2026-12-23

Patch release adding server-side routine scheduling, Home routine deletion UI, and 1-tap receipt scanning from Finance Snapshot.

### Added
- **Server-Side Routine Scheduler (`backend/`):**
  - Background `asyncio` scheduler loop wired into FastAPI `lifespan` (`jarvis_routine_scheduler_enabled`, `jarvis_routine_scheduler_poll_seconds`, disabled automatically in `test` env) running `trigger_type == "schedule"` routines according to `schedule_time`, `schedule_days`, user local timezone, `quiet_hours`, and same-day idempotency.
  - User-scoped `POST /api/v1/routines/run-due` endpoint for manual, cron, or WorkManager scheduled routine triggers.
- **Mobile Home UX Polish (`mobile/`):**
  - Routine delete button with destructive confirmation dialog on Home `Routines` card, clearing any stale `lastRoutineRun` banner matching the deleted routine.
  - 1-tap `Scan Receipt` shortcut on Home `Finance Snapshot` card with Camera/Gallery bottom sheet switching straight into Chat receipt extraction (`mode: 'receipt'`).

### Fixed
- Snapshotted due routine targets and user preferences before loop execution with `db.rollback()` error isolation in `routine_scheduler.py` to prevent async SQLAlchemy `MissingGreenlet` errors when one scheduled routine fails.

### Verification
- Backend: `ruff check backend` clean, `pytest backend/tests` (260 passed), `backend/scripts/smoke_e2e.py` (`SMOKE_E2E: PASS`), Alembic `0005` clean.
- Mobile: `flutter analyze` clean (0 issues), `flutter test` (141 passed), Android release APK built cleanly (`53.0 MB`).

## [0.4.0] - 2026-12-23

Personal Digital Control Center release (**Phase 4**): Personal Finance, Camera & Visual Input, and User-Defined Routines & Trusted Automation.

### Added
- **Personal Finance (`backend/`, `mobile/`):**
  - `finance_transactions`, `finance_budgets`, and `finance_goals` tables (Alembic migration `0004`, dual-mode SQLite/Postgres) with `Numeric(14, 2)` precision and strict `user_id` isolation.
  - CRUD endpoints (`/api/v1/finance/{transactions,budgets,goals,summary}`), deterministic auto-categorization, local-timezone monthly/custom-range cashflow analytics, budget tracking, and savings goals with auto-completion.
  - 6 assistant tools + Autonomy Engine integration (`record_transaction` Level 4 with Undo; `set_budget`, `update_savings_goal`, `delete_transaction` Level 3 with full Undo) and `budget_exceeded` / `budget_warning` (`>=80%`) Daily Briefing insights.
  - Mobile Home `Finance Snapshot` card (`Spent`/`Income`/`Net`, over-budget badges, savings goal progress, `+ Record` bottom sheet, `Budget` upsert dialog) and numeric Finance preview/editing in `ApprovalActionCard` and `ExecutedActionStrip`.
- **Camera & Visual Input (`backend/`, `mobile/`):**
  - Multimodal image input support across all 5 LLM adapter providers (`gemini` `inlineData`, `openai`/`openrouter`/`ollama` `image_url`, `anthropic` base64 image blocks) preserving existing text, tool calling, and `raw_turn` signatures.
  - `POST /api/v1/vision/analyze` with JPEG/PNG/WEBP magic-byte verification, 5 MiB payload guard (`413`), conversation isolation, graceful non-JSON fallback, and mandatory `require_approval=True` (`pending` proposals for extracted receipts, tasks, reminders, and memories).
  - Mobile `image_picker` integration with injectable `VisionImagePicker`, client-side magic-byte/size pre-validation, 1600px downscale, 65s upload timeout, and Chat camera capture sheet (`Auto`/`Receipt`/`Note`/`Document`) rendering inline `ApprovalActionCard`s.
- **User-Defined Routines & Trusted Automation (`backend/`, `mobile/`):**
  - `routines` and `routine_runs` tables (Alembic migration `0005`, reversible) with strict multi-user and conversation isolation.
  - 3 idempotent built-in presets (`morning_kickoff`, `evening_wrapup`, `weekly_review`), cross-domain pipeline steps (`summarize_tasks`, `check_calendar`, `summarize_unread_emails`, `finance_check`, `daily_briefing`, `propose_task`, `propose_reminder`), per-step error isolation (`completed`/`partial`/`failed`), `dry_run` preview, `ROUTINE_DISABLED` guard, and `auto_execute` Trusted Automation vs mandatory approval gates.
  - `/api/v1/routines/*` REST API, 2 assistant tools (`list_routines`, `run_routine`), and Mobile Home `Routines` card with 1-tap preset installation, enable/disable switch, 1-tap `Run` + summary banner, and custom routine creation sheet.

### Fixed
- Rejected JSON boolean coercion (`true` -> `1.0`) on numeric Finance fields (`mode="before"` validators) and non-finite `NaN`/`Infinity` values in Mobile Finance inputs.
- Fixed microtask re-entrancy race on Chat image picker (`_isPickingImage` guard set synchronously before `await`) and corrected Gmail summary field (`summary_text`) in connected Routine runs.
- Hardened `mobile/android/gradle.properties` (`-Xmx2G`, `kotlin.daemon.jvmargs=-Xmx1G`, `kotlin.incremental=false`) to prevent Windows paging-file OOM and cross-drive Kotlin incremental compilation failures during release APK builds.

### Verification
- Backend: `ruff check backend` clean, `pytest backend/tests` (252 passed), `backend/scripts/smoke_e2e.py` (`SMOKE_E2E: PASS`), Alembic `0005` reversible `upgrade/check/downgrade/upgrade` clean.
- Mobile: `flutter analyze` clean (0 issues), `flutter test` (135 passed), Android release APK built cleanly (`53.0 MB`).

## [0.3.0] - 2026-12-23

Connected JARVIS release (**Phase 3**): external account vault, Google Calendar, Gmail Intelligence, Google Drive, and Notion integrations.

### Added
- **External Integration Foundation & OAuth2 Vault (`backend/`):**
  - `integration_connections` table (Alembic migration `0003`, dual-mode SQLite/Postgres) storing Fernet-encrypted OAuth2 tokens and direct credentials (`ics_url`, `api_token`) scoped per `user_id`.
  - `/api/v1/integrations` catalog (`google_calendar`, `gmail`, `google_drive`, `notion`), single-use JWT CSRF `state`, OAuth2 authorize/callback (with XSS-escaped browser-friendly HTML confirmation when `Accept: text/html`), automatic token refresh with secret sanitization and honest `needs_reauth` vs transient `503` handling, and clean disconnect with audit logging.
  - Mandatory Level 3 Approval guard for `EXTERNAL_WRITE_ACTIONS` (`create/update/delete_calendar_event`, `create_email_draft`, `send_email`) preventing silent external mutations.
- **Google Calendar Integration (`backend/`, `mobile/`):**
  - Dual-mode connector supporting OAuth2 Google Calendar REST v3 (read + write via Approval Card) and pure-Python RFC 5545 `.ics` read-only feeds (including all-day `VALUE=DATE` and `TZID` handling).
  - `/api/v1/calendar/{events,conflicts}`, overlap conflict detection, 5 assistant tools (`list_calendar_events`, `check_calendar_conflicts`, `create/update/delete_calendar_event`), atomic `/approve` execution hooks (`commit=False` during refresh), and best-effort integration into Daily Briefing (`calendar_conflicts` insight) and Context Assembly.
  - Mobile `Connected Accounts` card outside *Advanced Settings* (`url_launcher` 1-tap OAuth with clipboard fallback, direct ICS/Notion token dialog, `needs_reauth` reconnect banner, manual Refresh button, and one-shot `AppLifecycleState.resumed` auto-refresh), best-effort Home `Today's Calendar` card, and structured calendar payload editing in `ApprovalActionCard`.
- **Gmail Intelligence (`backend/`, `mobile/`):**
  - Gmail REST v1 connector (`/api/v1/gmail/messages`, `/messages/{id}`, `/summarize` with LLM + deterministic fallback, `/messages/{id}/extract-actions` strictly proposing `pending` tasks/reminders per PRD §7.6).
  - 5 assistant tools (`list_emails`, `read_email`, `summarize_emails`, `create_email_draft`, `send_email`), atomic `/approve` execution hooks with CRLF header-injection protection, high-risk styling and structured `To`/`CC`/`BCC`/`Subject`/`Body` editor in `ApprovalActionCard`, and `ExecutedActionStrip` email labels.
- **Google Drive & Notion Read-Only Discovery (`backend/`):**
  - Google Drive REST v3 search (safe query escaping, `trashed = false`), Google Docs/Slides/Sheets export and text media retrieval (rejecting binary files with `400 UNSUPPORTED_FILE_TYPE`).
  - Notion API search and rich-text block extraction supporting both `oauth2` and direct `api_token` (`Notion-Version: 2022-06-28`).
  - `/api/v1/drive/*`, `/api/v1/notion/*`, 4 read-only Level 0 assistant tools (`search_drive_files`, `read_drive_file`, `search_notion_pages`, `read_notion_page`), and zero-network `Connected External Integrations:` system prompt hints in `context_builder.py`.

### Fixed
- Eliminated UTC midnight boundary flake in `backend/tests/test_calendar.py` briefing merge test.

### Verification
- Backend: `ruff check backend` clean, `pytest backend/tests` (213 passed), `backend/scripts/smoke_e2e.py` (`SMOKE_E2E: PASS`), Alembic `upgrade head` + `check` clean.
- Mobile: `flutter analyze` clean (0 issues), `flutter test` (109 passed).

## [0.2.0] - 2026-12-22

Personal Intelligence release (**Phase 2**) and daily-use hardening.

### Added
- **Daily Briefing & Proactive Insights (`backend/`, `mobile/`):**
  - `daily_briefings` table (Alembic migration `0002`) with per-day local timezone caching, automatic cache invalidation on language/timezone change, concurrent generation race protection, LLM narrative generation (`fast` -> `smart` fallback -> deterministic fallback), and weekday/local-time context grounding.
  - Proactive insights engine (`overdue_backlog`, `pending_approvals`, `busy_day`, `upcoming_reminders`, `unscheduled_tasks`) respecting `proactivity_level` (`quiet`/`balanced`/`proactive`) and cross-midnight `quiet_hours`.
  - Home Daily Briefing card with insight pills and manual refresh, plus Profile Personalization controls (IANA timezone quick-pick chips, language, proactivity, quiet hours).
- **Smart Memory Retrieval & Deduplication (`backend/`):**
  - Local 64-dim L2-normalized hybrid retrieval (`BM25/IDF + cosine + tag + recency`) with `GET /api/v1/memories/search` and `pgvector`-ready `embedding_json` persistence.
  - Exact normalized deduplication with undo safety (`can_undo=false` on merged entries).
- **On-Device Voice Interaction (`mobile/`):**
  - Speech-to-Text (`speech_to_text`) microphone capture with live transcript, cancel/error banners, and generation guards against stale callbacks.
  - Text-to-Speech (`flutter_tts`) per-message `Listen`/`Stop` controls, `Auto-read replies` toggle, speech text sanitization, and tab-switch stop handling.
- **Android Proactive Background Sync (`mobile/`):**
  - Periodic Android `WorkManager` sync (`proactive_sync_service.dart`) reconciling upcoming reminders silently and delivering at most one daily briefing notification per day on channel `jarvis_briefings` outside `quiet_hours`.
  - Full Android alarm and WorkManager lifecycle reconciliation across app restarts and automatic cancellation on logout.
- **Cloud Deploy & Daily-Use Onboarding (`backend/`, `mobile/`, `docs/`):**
  - Async PostgreSQL URL normalizer for Neon/Supabase (`pgbouncer` stripping, `statement_cache_size=0`), `render.yaml`, `${PORT:-8000}` Dockerfile support, and `docs/DEPLOY_FREE.md`.
  - Compile-time `JARVIS_DEFAULT_SERVER_URL` auto-connect, cold-start retry without forced logout, natural status labels, and collapsible *Advanced Settings*.

### Fixed
- Modern LLM provider compatibility (`gemini-3.5-flash-lite` default for `smart` and `fast` slots, reasoning/thought-signature preservation, provider-specific token parameters, HTTP `429`/`503`/`529` retry with `Retry-After` backoff).
- Atomic single-transaction action execution, conditional DB claim preventing double approvals, strict `explicit=true` memory gate, and multi-write batch approval enforcement.
- UTC timestamp normalization across SQLite/Postgres, assistant local timezone parsing, rejection of past reminders via chat (`REMINDER_IN_PAST`), and live-LLM honesty flags preventing false confirmation of `pending` proposals.
- Android 13+ notification permission flow and real-device alarm reconciliation.

### Verification
- Backend: `ruff check backend` clean, `pytest backend/tests` (164 passed), `backend/scripts/smoke_e2e.py` (`SMOKE_E2E: PASS`).
- Mobile: `flutter analyze` clean (0 issues), `flutter test` (90 passed), physical Android release APK verified end-to-end on Infinix X6853 (Android 16).

## [0.1.0] - 2026-12-06

Initial open-source release of **JARVIS — Personal AI Operating Layer** (Phase 1 Core).

### Added
- **Backend Core (`backend/`):**
  - Dual-mode database schema (11 core tables with `user_id` scoping) supporting zero-Docker SQLite and production PostgreSQL + `pgvector` via SQLAlchemy async + Alembic migrations.
  - Local authentication with First-Run Owner Setup, Argon2 password hashing, JWT access/refresh token rotation with replay rejection, and `ALLOW_SIGNUP=false` single-user default gate.
  - Hybrid BYOK multi-provider LLM configuration (`smart` and `fast` slots) for Gemini, OpenAI, Anthropic, OpenRouter, and keyless Ollama with Fernet encryption at rest, masked API responses, and `/test` connection probing.
  - Core productivity & memory REST APIs: Tasks, Reminders, Personal Memories, User Preferences, and aggregated Dashboard Summary.
  - Risk-tiered Autonomy Engine (Levels 0–4) with inline Action Proposals (`/approve` with payload override, `/reject`, idempotent `/undo`) and Audit Logs.
  - Deterministic Context Assembly + Conversational Orchestrator with 11 assistant tools and real-time Server-Sent Events (SSE) chat streaming (`POST /api/v1/conversations/{id}/messages`).
  - Runtime security guard refusing default/placeholder secrets outside `development`, strict integer validation for `autonomy_rules`, input trimming/email validation, and uniform JSON `500 INTERNAL_ERROR` responses.
  - Production `backend/Dockerfile` running `alembic upgrade head` automatically before starting `uvicorn`, plus `docker-compose.yml`.
  - Isolated cross-process HTTP/SSE smoke verification script (`backend/scripts/smoke_e2e.py`).
- **Mobile & Web Client (`mobile/`):**
  - Dual-mode Flutter design system (`Graphite Folio` dark + `Pocket Field Ledger` light) with persisted theme preference and Flutter Web target support (`mobile/web/`).
  - Auth & Server URL Gate with health/status probing, URL edit invalidation, and OS-backed secure token storage (`flutter_secure_storage`) with concurrent `401` refresh lock.
  - 4-Tab Command Center (`Home`, `Chat`, `Tasks`, `Profile`):
    - **Home:** Today's tasks, overdue indicators, upcoming reminders, pending Approval Cards, one-tap Undo strips, quick capture bar, and live `smart` slot status pill.
    - **Chat:** Streaming SSE conversation UI with auto-scroll, conversation switcher, inline Approval/Executed action cards, and structured `Fields`/`JSON` payload editor.
    - **Tasks & Reminders:** Full CRUD with custom date/time pickers, device-local timestamp display, and Android offline local notification sync (`flutter_local_notifications`).
    - **Profile:** Personal Memory CRUD/filter/search/toggle, BYOK AI slot editor & connection test, Autonomy Policy toggles (`4 <-> 3`), Audit Log viewer, theme toggle, and Sign Out.
- **Documentation (`docs/`, `README.md`, `PRODUCT.md`, `DESIGN.md`):**
  - Technical architecture (`docs/ARCHITECTURE.md`), Phase 1 API & UX specification (`docs/PHASE1_SPEC.md`), and UI design system & visual references (`docs/design/`).

### Verification
- Backend: `ruff check backend` clean, `pytest backend/tests` (36 passed), `backend/scripts/smoke_e2e.py` (`SMOKE_E2E: PASS`).
- Mobile/Web: `flutter analyze` clean (0 issues), `flutter test` (40 passed).
