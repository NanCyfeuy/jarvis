package io.github.nancyfeuy.jarvis

import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import android.content.pm.PackageManager.ComponentEnabledSetting
import android.os.Build

/**
 * The icon of the app on the home screen. Each icon is an alias of [AppActivity] in the manifest,
 * and one of them is switched on. Widgets, notifications and shortcuts open [AppActivity] itself,
 * so they do not depend on the alias.
 */
object LauncherIcon {
    private const val DEFAULT = "wink"
    private const val CHOSEN = "chosen"

    /**
     * Home screens remember these names, so they can never change. `MainActivity` was the activity
     * itself in earlier versions: icons that were placed then keep working.
     */
    private val aliases = mapOf(
        DEFAULT to "MainActivity",
        "night" to "IconNight",
        "smile" to "IconSmile",
        "bowTie" to "IconBowTie",
    )

    private fun choice(context: Context) =
        context.getSharedPreferences("launcher_icon", Context.MODE_PRIVATE)

    /** Remembers the icon called [name]. It appears with the next [apply]. */
    fun choose(context: Context, name: String): Boolean {
        if (name !in aliases) {
            return false
        }
        choice(context).edit().putString(CHOSEN, name).apply()
        return true
    }

    /** Shows the chosen icon. Does nothing when it is there already. */
    fun apply(context: Context) {
        val manager = context.packageManager
        val chosen = choice(context).getString(CHOSEN, null)?.takeIf { it in aliases } ?: DEFAULT
        // First the one that is switched on, so that the app is never without an icon.
        val changes = aliases.keys.sortedByDescending { it == chosen }.mapNotNull { name ->
            val alias = ComponentName(context.packageName, "$PACKAGE.${aliases[name]}")
            val state = stateOf(isOn = name == chosen, isDefault = name == DEFAULT)
            if (manager.getComponentEnabledSetting(alias) == state) null else alias to state
        }
        if (changes.isEmpty()) {
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            manager.setComponentEnabledSettings(
                changes.map { (alias, state) ->
                    ComponentEnabledSetting(alias, state, PackageManager.DONT_KILL_APP)
                },
            )
        } else {
            for ((alias, state) in changes) {
                manager.setComponentEnabledSetting(alias, state, PackageManager.DONT_KILL_APP)
            }
        }
    }

    /** What the manifest says is left as it is, so that an untouched app stays untouched. */
    private fun stateOf(isOn: Boolean, isDefault: Boolean) = when {
        isOn == isDefault -> PackageManager.COMPONENT_ENABLED_STATE_DEFAULT
        isOn -> PackageManager.COMPONENT_ENABLED_STATE_ENABLED
        else -> PackageManager.COMPONENT_ENABLED_STATE_DISABLED
    }

    private const val PACKAGE = "io.github.nancyfeuy.jarvis"
}
