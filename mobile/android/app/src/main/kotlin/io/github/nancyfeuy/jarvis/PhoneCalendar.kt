package io.github.nancyfeuy.jarvis

import android.Manifest
import android.accounts.Account
import android.accounts.AccountManager
import android.app.Activity
import android.content.ContentResolver
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.database.ContentObserver
import android.database.Cursor
import android.net.Uri
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.provider.CalendarContract
import android.provider.CalendarContract.Attendees
import android.provider.CalendarContract.Calendars
import android.provider.CalendarContract.Events
import android.provider.CalendarContract.Instances
import android.provider.CalendarContract.Reminders
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.UUID
import java.util.concurrent.Executors

/**
 * The calendar store of Android. It only does what it is told: what may be written or deleted is
 * decided in Dart. A query that fails throws, and never answers with an empty list.
 */
class PhoneCalendar(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "jarvis/phone_calendar")
    private val resolver get() = activity.contentResolver
    private val main = Handler(Looper.getMainLooper())
    private val store by lazy {
        activity.getSharedPreferences("phone_calendar", Context.MODE_PRIVATE)
    }
    private val worker = Executors.newSingleThreadExecutor()
    private var pendingPermission: MethodChannel.Result? = null
    private var observer: ContentObserver? = null
    private var pendingAccount: MethodChannel.Result? = null

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "permission" -> result.success(isAllowed())
                "askPermission" -> askPermission(result)
                "openSettings" -> result.success(openSettings())
                "syncsAccounts" -> result.success(ContentResolver.getMasterSyncAutomatically())
                "syncNow" -> answer(result) { syncNow(call.argument<String>("calendar_id")!!) }
                "canSync" -> answer(result) { account()?.let(::isVisible) ?: true }
                "askAccount" -> askAccount(result)
                "openSyncSettings" -> result.success(openSyncSettings())
                "installationId" -> result.success(installationId())
                "watch" -> {
                    watch()
                    result.success(null)
                }
                "open" -> result.success(open(call))
                "calendars" -> answer(result) { calendars() }
                "instances" -> answer(result) {
                    instances(call.long("from")!!, call.long("to")!!)
                }
                "events" -> answer(result) { byRow(call.argument<List<Number>>("rows")!!) }
                "find" -> answer(result) { byMark(call.argument<List<String>>("ids")!!) }
                "count" -> answer(result) { count(call.argument<String>("calendar_id")!!) }
                "put" -> answer(result) { put(call) }
                "hush" -> answer(result) { hush() }
                "delete" -> answer(result) {
                    resolver.delete(eventUri(call.long("row")!!), null, null)
                }
                "deleteOne" -> answer(result) {
                    putOne(call, ContentValues().apply {
                        put(Events.STATUS, Events.STATUS_CANCELED)
                    })
                }
                "putOne" -> answer(result) { putOne(call, values(call)) }
                else -> result.notImplemented()
            }
        }
    }

    fun close() {
        observer?.let(resolver::unregisterContentObserver)
        observer = null
        channel.setMethodCallHandler(null)
        worker.shutdown()
    }

    /** True when the result belongs to this class. */
    fun onRequestPermissionsResult(requestCode: Int): Boolean {
        if (requestCode != PERMISSION_REQUEST) {
            return false
        }
        pendingPermission?.success(isAllowed())
        pendingPermission = null
        return true
    }

    private fun isAllowed() = PERMISSIONS.all {
        activity.checkSelfPermission(it) == PackageManager.PERMISSION_GRANTED
    }

    private fun askPermission(result: MethodChannel.Result) {
        when {
            isAllowed() -> result.success(true)
            pendingPermission != null -> result.error("BUSY", null, null)
            else -> {
                pendingPermission = result
                activity.requestPermissions(PERMISSIONS, PERMISSION_REQUEST)
            }
        }
    }

    /** The account of the connected calendar, or null for a calendar that is only on the phone. */
    private fun account(): Account? {
        val calendarId = store.getString("calendar_id", null) ?: return null
        val (name, type) = query(
            Calendars.CONTENT_URI,
            arrayOf(Calendars.ACCOUNT_NAME, Calendars.ACCOUNT_TYPE),
            "${Calendars._ID} = ${calendarId.toLong()}",
        ) { it.text(Calendars.ACCOUNT_NAME) to it.text(Calendars.ACCOUNT_TYPE) }
            .firstOrNull() ?: return null
        if (name.isNullOrEmpty() || type.isNullOrEmpty() ||
            type == CalendarContract.ACCOUNT_TYPE_LOCAL
        ) {
            return null
        }
        return Account(name, type)
    }

    private fun isVisible(account: Account) =
        AccountManager.get(activity).getAccountsByType(account.type).any { it == account }

    /**
     * Asks Android to sync this calendar with its account, and nothing else of the account.
     * Android ignores this without a word for an account that the user did not allow.
     */
    private fun syncNow(calendarId: String): Boolean {
        store.edit().putString("calendar_id", calendarId).apply()
        val account = account() ?: return true
        if (!isVisible(account)) {
            return false
        }
        ContentResolver.requestSync(
            account,
            CalendarContract.AUTHORITY,
            Bundle().apply {
                putBoolean(ContentResolver.SYNC_EXTRAS_MANUAL, true)
                putBoolean(ContentResolver.SYNC_EXTRAS_EXPEDITED, true)
            },
        )
        return true
    }

    /** Shows the question of Android for the account. Choosing it lets the app ask for a sync. */
    private fun askAccount(result: MethodChannel.Result) {
        if (pendingAccount != null) {
            result.error("BUSY", null, null)
            return
        }
        pendingAccount = result
        worker.execute {
            val account = runCatching { account() }.getOrNull()
            main.post {
                val isShown = account != null && runCatching {
                    activity.startActivityForResult(
                        AccountManager.newChooseAccountIntent(
                            account, listOf(account), arrayOf(account.type), null, null, null, null,
                        ),
                        ACCOUNT_REQUEST,
                    )
                }.isSuccess
                if (!isShown) {
                    answerAccount(false)
                }
            }
        }
    }

    /** True when the result belongs to this class. */
    fun onActivityResult(requestCode: Int, resultCode: Int): Boolean {
        if (requestCode != ACCOUNT_REQUEST) {
            return false
        }
        answerAccount(resultCode == Activity.RESULT_OK)
        return true
    }

    private fun answerAccount(isAllowed: Boolean) {
        pendingAccount?.success(isAllowed)
        pendingAccount = null
    }

    /** Android has no page for one account that every phone opens. */
    private fun openSyncSettings(): Boolean = runCatching {
        activity.startActivity(Intent(Settings.ACTION_SYNC_SETTINGS))
    }.isSuccess

    private fun openSettings(): Boolean = runCatching {
        activity.startActivity(
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS)
                .setData(Uri.fromParts("package", activity.packageName, null)),
        )
    }.isSuccess

    /** A random name of this installation, which a new installation does not have. */
    private fun installationId(): String {
        return store.getString("installation_id", null)
            ?: UUID.randomUUID().toString().also {
                store.edit().putString("installation_id", it).apply()
            }
    }

    private fun watch() {
        if (observer != null || !isAllowed()) {
            return
        }
        val watching = object : ContentObserver(main) {
            override fun onChange(selfChange: Boolean) {
                channel.invokeMethod("changed", null)
            }
        }
        runCatching {
            resolver.registerContentObserver(CalendarContract.CONTENT_URI, true, watching)
            observer = watching
        }
    }

    private fun open(call: MethodCall): Boolean = runCatching {
        activity.startActivity(
            Intent(Intent.ACTION_VIEW)
                .setData(eventUri(call.long("row")!!))
                .putExtra(CalendarContract.EXTRA_EVENT_BEGIN_TIME, call.long("begin_ms")!!)
                .putExtra(CalendarContract.EXTRA_EVENT_END_TIME, call.long("end_ms")!!),
        )
    }.isSuccess

    private fun MethodCall.long(name: String): Long? = argument<Number>(name)?.toLong()

    private fun eventUri(row: Long) = ContentUris.withAppendedId(Events.CONTENT_URI, row)

    /** Runs off the main thread. The error names no content of the calendar. */
    private fun answer(result: MethodChannel.Result, work: () -> Any?) {
        worker.execute {
            val outcome = runCatching {
                if (!isAllowed()) {
                    throw SecurityException()
                }
                work()
            }
            main.post {
                outcome.fold(result::success) { error ->
                    result.error(
                        if (error is SecurityException) "NO_PERMISSION" else "FAILED",
                        error.javaClass.simpleName,
                        null,
                    )
                }
            }
        }
    }

    private fun <T> query(
        uri: Uri,
        columns: Array<String>,
        selection: String? = null,
        arguments: Array<String>? = null,
        read: (Cursor) -> T,
    ): List<T> {
        val cursor = resolver.query(uri, columns, selection, arguments, null)
            ?: throw IllegalStateException("The calendar does not answer")
        return cursor.use {
            buildList {
                while (it.moveToNext()) {
                    add(read(it))
                }
            }
        }
    }

    private fun Cursor.text(column: String): String? = getString(getColumnIndexOrThrow(column))

    private fun Cursor.number(column: String): Long? {
        val index = getColumnIndexOrThrow(column)
        return if (isNull(index)) null else getLong(index)
    }

    /** The visible calendars that can be written to. */
    private fun calendars(): List<Map<String, Any?>> = query(
        Calendars.CONTENT_URI,
        arrayOf(
            Calendars._ID,
            Calendars.CALENDAR_DISPLAY_NAME,
            Calendars.ACCOUNT_NAME,
            Calendars.ACCOUNT_TYPE,
            Calendars.OWNER_ACCOUNT,
            Calendars.CALENDAR_COLOR,
            Calendars.IS_PRIMARY,
        ),
        "${Calendars.VISIBLE} = 1 AND ${Calendars.CALENDAR_ACCESS_LEVEL} >= " +
            "${Calendars.CAL_ACCESS_CONTRIBUTOR}",
    ) {
        val account = it.text(Calendars.ACCOUNT_NAME)
        mapOf(
            "calendar_id" to it.number(Calendars._ID).toString(),
            "name" to it.text(Calendars.CALENDAR_DISPLAY_NAME),
            "account_name" to account,
            "account_type" to it.text(Calendars.ACCOUNT_TYPE),
            "color" to it.number(Calendars.CALENDAR_COLOR),
            "primary" to (it.number(Calendars.IS_PRIMARY) == 1L ||
                account == it.text(Calendars.OWNER_ACCOUNT)),
        )
    }

    /** Each time of each event of all visible calendars between two moments. */
    private fun instances(from: Long, to: Long): List<Map<String, Any?>> {
        val uri = Instances.CONTENT_URI.buildUpon()
        ContentUris.appendId(uri, from)
        ContentUris.appendId(uri, to)
        val found = query(
            uri.build(),
            arrayOf(Instances.EVENT_ID, Instances.BEGIN, Instances.END),
            "${Calendars.VISIBLE} = 1",
        ) {
            Triple(
                it.number(Instances.EVENT_ID)!!,
                it.number(Instances.BEGIN)!!,
                it.number(Instances.END)!!,
            )
        }
        val events = byRow(found.map { it.first }.distinct(), withGuests = false)
            .associateBy { it["row"] as Long }
        return found.mapNotNull { (row, begin, end) ->
            val event = events[row] ?: return@mapNotNull null
            if (event["canceled"] == true) {
                return@mapNotNull null
            }
            event + mapOf("begin_ms" to begin, "end_ms" to end)
        }
    }

    private fun byRow(
        rows: List<Number>,
        withGuests: Boolean = true,
    ): List<Map<String, Any?>> = rows.chunked(CHUNK).flatMap { chunk ->
        rows(
            "${Events._ID} IN (${marks(chunk.size)})",
            chunk.map { it.toLong().toString() },
            withGuests,
        )
    }

    /** The rows that carry the mark of one of these events of JARVIS, in any calendar. */
    private fun byMark(ids: List<String>): List<Map<String, Any?>> =
        ids.chunked(CHUNK / 5).flatMap { chunk ->
            val plain = chunk.map { it.replace("-", "") }
            val uids = chunk.map { "$it@jarvis" } + plain.map { "$it@google.com" }
            val links = chunk.map { "$LINK$it" }
            rows(
                "${Events.UID_2445} IN (${marks(uids.size)}) OR " +
                    "${Events.CUSTOM_APP_URI} IN (${marks(links.size)}) OR " +
                    "${Events._SYNC_ID} IN (${marks(plain.size)})",
                uids + links + plain,
                false,
            )
        }

    private fun marks(count: Int) = List(count) { "?" }.joinToString()

    private fun rows(
        selection: String,
        arguments: List<String>,
        withGuests: Boolean,
    ): List<Map<String, Any?>> = query(
        Events.CONTENT_URI,
        arrayOf(
            Events._ID,
            Events.CALENDAR_ID,
            Events._SYNC_ID,
            Events.UID_2445,
            Events.CUSTOM_APP_URI,
            Events.TITLE,
            Events.DESCRIPTION,
            Events.EVENT_LOCATION,
            Events.DTSTART,
            Events.DTEND,
            Events.DURATION,
            Events.ALL_DAY,
            Events.EVENT_TIMEZONE,
            Events.RRULE,
            Events.STATUS,
            Events.DELETED,
            Events.ORIGINAL_ID,
            Events.CALENDAR_ACCESS_LEVEL,
        ),
        selection,
        arguments.toTypedArray(),
    ) {
        val row = it.number(Events._ID)!!
        val syncId = it.text(Events._SYNC_ID)
        mapOf(
            "row" to row,
            "calendar_id" to it.number(Events.CALENDAR_ID).toString(),
            "sync_id" to syncId,
            "copy_of" to copyOf(
                it.text(Events.CUSTOM_APP_URI),
                it.text(Events.UID_2445),
                syncId,
            ),
            "title" to (it.text(Events.TITLE) ?: ""),
            "note" to it.text(Events.DESCRIPTION),
            "place" to it.text(Events.EVENT_LOCATION),
            "start_ms" to it.number(Events.DTSTART),
            "end_ms" to it.number(Events.DTEND),
            "duration" to it.text(Events.DURATION),
            "all_day" to (it.number(Events.ALL_DAY) == 1L),
            "time_zone" to it.text(Events.EVENT_TIMEZONE),
            "rrule" to it.text(Events.RRULE)?.ifEmpty { null },
            "canceled" to (it.number(Events.STATUS) == Events.STATUS_CANCELED.toLong()),
            "deleted" to (it.number(Events.DELETED) == 1L),
            "exception" to (it.number(Events.ORIGINAL_ID) != null),
            "writable" to ((it.number(Events.CALENDAR_ACCESS_LEVEL) ?: 0L) >=
                Calendars.CAL_ACCESS_CONTRIBUTOR),
            "guests" to (withGuests && hasGuests(row)),
        )
    }

    /** One attendee alone is the owner of the calendar. */
    private fun hasGuests(row: Long): Boolean = query(
        Attendees.CONTENT_URI,
        arrayOf(Attendees._ID),
        "${Attendees.EVENT_ID} = ?",
        arrayOf(row.toString()),
    ) { }.size > 1

    private fun copyOf(link: String?, uid: String?, syncId: String?): String? {
        if (link != null && link.startsWith(LINK)) {
            return link.removePrefix(LINK)
        }
        if (uid != null && uid.endsWith("@jarvis")) {
            return uid.removeSuffix("@jarvis")
        }
        // A copy that was made over the network has the ID of its event without the dashes.
        val plain = listOfNotNull(syncId, uid?.removeSuffix("@google.com"))
            .firstOrNull(PLAIN_ID::matches) ?: return null
        return PLAIN_ID.find(plain)!!.destructured.let { (a, b, c, d, e) -> "$a-$b-$c-$d-$e" }
    }

    private fun count(calendarId: String): Int = query(
        Events.CONTENT_URI,
        arrayOf(Events._ID),
        "${Events.CALENDAR_ID} = ?",
        arrayOf(calendarId),
    ) { }.size

    /** Only what is named in the call is written. A named null empties the column. */
    private fun values(call: MethodCall): ContentValues {
        val fields = call.argument<Map<String, Any?>>("fields").orEmpty()
        val values = ContentValues()
        for ((name, column) in COLUMNS) {
            if (!fields.containsKey(name)) {
                continue
            }
            when (val value = fields[name]) {
                null -> values.putNull(column)
                is Boolean -> values.put(column, if (value) 1 else 0)
                is Number -> values.put(column, value.toLong())
                else -> values.put(column, value.toString())
            }
        }
        if (fields.containsKey("time_zone")) {
            values.putNull(Events.EVENT_END_TIMEZONE)
        }
        return values
    }

    /** Inserts without a row, and changes the row otherwise. Returns the row. */
    private fun put(call: MethodCall): Long {
        val values = values(call)
        val copyOf = call.argument<String>("copy_of")
        var row = call.long("row")
        if (copyOf != null) {
            // The ID that a calendar was given stays, as its sync knows the event by it.
            if (row == null) {
                values.put(Events.UID_2445, "$copyOf@jarvis")
            }
            values.put(Events.CUSTOM_APP_PACKAGE, activity.packageName)
            values.put(Events.CUSTOM_APP_URI, "$LINK$copyOf")
            // JARVIS rings itself.
            values.put(Events.HAS_ALARM, 0)
        }
        if (row == null) {
            values.put(Events.CALENDAR_ID, call.argument<String>("calendar_id")!!.toLong())
            val uri = resolver.insert(Events.CONTENT_URI, values)
                ?: throw IllegalStateException("The event was not created")
            row = ContentUris.parseId(uri)
            if (copyOf != null) {
                store.edit().putStringSet(LOUD, loud() + row.toString()).apply()
            }
        } else if (resolver.update(eventUri(row), values, null, null) == 0) {
            throw IllegalStateException("The event was not changed")
        }
        if (copyOf != null) {
            removeReminders(row)
        }
        return row
    }

    private fun removeReminders(row: Long) = resolver.delete(
        Reminders.CONTENT_URI,
        "${Reminders.EVENT_ID} = ?",
        arrayOf(row.toString()),
    )

    /** The copies that were not seen with their account yet. At first, all that are there. */
    private fun loud(): Set<String> = store.getStringSet(LOUD, null) ?: query(
        Events.CONTENT_URI,
        arrayOf(Events._ID),
        "${Events.CUSTOM_APP_PACKAGE} = ?",
        arrayOf(activity.packageName),
    ) { it.number(Events._ID).toString() }.toSet()

    /**
     * An account gives a new event its default reminders once it has it, and JARVIS rings itself.
     * They are removed once, so that a reminder the user adds later stays. Returns how many
     * events had some.
     */
    private fun hush(): Int {
        val rows = loud()
        val found = rows.chunked(CHUNK).flatMap { chunk ->
            query(
                Events.CONTENT_URI,
                arrayOf(Events._ID, Events._SYNC_ID, Events.DIRTY),
                "${Events._ID} IN (${marks(chunk.size)}) AND ${Events.DELETED} = 0",
                chunk.toTypedArray(),
            ) {
                it.number(Events._ID)!! to
                    (it.text(Events._SYNC_ID) != null && it.number(Events.DIRTY) == 0L)
            }
        }
        val (synced, waiting) = found.partition { it.second }
        val count = synced.count { removeReminders(it.first) > 0 }
        store.edit().putStringSet(LOUD, waiting.map { it.first.toString() }.toSet()).apply()
        return count
    }

    /** Changes or cancels one time of a series. */
    private fun putOne(call: MethodCall, values: ContentValues): Boolean {
        values.put(Events.ORIGINAL_INSTANCE_TIME, call.long("begin_ms")!!)
        val uri = ContentUris.withAppendedId(Events.CONTENT_EXCEPTION_URI, call.long("row")!!)
        resolver.insert(uri, values) ?: throw IllegalStateException("The time was not changed")
        return true
    }

    private companion object {
        const val PERMISSION_REQUEST = 7303
        const val ACCOUNT_REQUEST = 7304
        const val CHUNK = 500
        const val LINK = "jarvis://event/"
        const val LOUD = "loud_rows"
        val PLAIN_ID = Regex("([0-9a-f]{8})([0-9a-f]{4})([0-9a-f]{4})([0-9a-f]{4})([0-9a-f]{12})")
        val PERMISSIONS = arrayOf(
            Manifest.permission.READ_CALENDAR,
            Manifest.permission.WRITE_CALENDAR,
        )
        val COLUMNS = mapOf(
            "title" to Events.TITLE,
            "note" to Events.DESCRIPTION,
            "place" to Events.EVENT_LOCATION,
            "start_ms" to Events.DTSTART,
            "end_ms" to Events.DTEND,
            "duration" to Events.DURATION,
            "all_day" to Events.ALL_DAY,
            "time_zone" to Events.EVENT_TIMEZONE,
            "rrule" to Events.RRULE,
            "status" to Events.STATUS,
        )
    }
}
