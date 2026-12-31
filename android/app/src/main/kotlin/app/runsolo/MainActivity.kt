package app.runsolo

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.media.AudioManager
import android.location.LocationManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import android.util.Log
import android.view.WindowManager
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.core.splashscreen.SplashScreen.Companion.installSplashScreen
import app.runsolo.platform.BleApi
import app.runsolo.platform.BleApiImpl
import app.runsolo.platform.HealthApi
import app.runsolo.platform.HealthApiImpl
import app.runsolo.platform.PermissionKind
import app.runsolo.platform.PermissionStatus
import app.runsolo.platform.PermissionsApi
import app.runsolo.platform.PlaceApi
import app.runsolo.platform.PlaceApiImpl
import app.runsolo.platform.RecordMode
import app.runsolo.platform.RecorderApi
import app.runsolo.platform.RecorderApiImpl
import app.runsolo.platform.RecorderEventBus
import app.runsolo.platform.RecorderEventsStreamHandler
import app.runsolo.platform.EventTraceName
import app.runsolo.platform.LapSource
import app.runsolo.platform.ReplayConfig
import app.runsolo.platform.StorageApi
import app.runsolo.platform.StorageApiImpl
import app.runsolo.platform.toPigeon
import app.runsolo.platform.Units
import app.runsolo.core.replay.ReplayScenarios
import app.runsolo.record.LapInput
import app.runsolo.record.LocationSource
import app.runsolo.record.RecorderService
import app.runsolo.record.ReplayRunner
import androidx.health.connect.client.PermissionController
import com.google.android.gms.common.api.ResolvableApiException
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.LocationSettingsRequest
import com.google.android.gms.location.LocationRequest
import com.google.android.gms.location.Priority
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private lateinit var recorder: RecorderApiImpl
    private val permissionCallbacks = HashMap<Int, (Result<Boolean>) -> Unit>()
    private val healthContract = PermissionController.createRequestPermissionResultContract()
    private var healthCallback: ((Set<String>) -> Unit)? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        // Before super.onCreate (plan §4): shows the Lap Line splash on API 29+ and swaps
        // LaunchTheme for NormalTheme; Flutter's first frame dismisses it.
        // A recreated activity (config change, process death) gets the original VIEW intent
        // again; the saved flag says its link was already taken.
        initialLinkHandled = savedInstanceState?.getBoolean(KEY_INITIAL_LINK_HANDLED, false) == true
        installSplashScreen()
        super.onCreate(savedInstanceState)
    }

    override fun onSaveInstanceState(outState: Bundle) {
        super.onSaveInstanceState(outState)
        outState.putBoolean(KEY_INITIAL_LINK_HANDLED, initialLinkHandled)
    }

    /** The pre-start GPS probe never runs in the background (no service, no battery drain). */
    override fun onStop() {
        super.onStop()
        if (::recorder.isInitialized) {
            recorder.stopGpsProbe()
            // Nor Ready's heart rate: Dart asks again when Start/Ready is back in front.
            recorder.stopStrapHunt()
            recorder.inFront = false
        }
    }

    override fun onStart() {
        super.onStart()
        if (::recorder.isInitialized) recorder.inFront = true
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Application context: the recorder outlives this Activity (swipe from Recents mid-run).
        recorder = RecorderApiImpl(applicationContext)
        RecorderApi.setUp(flutterEngine.dartExecutor.binaryMessenger, recorder)
        BleApi.setUp(flutterEngine.dartExecutor.binaryMessenger, BleApiImpl(applicationContext))
        PlaceApi.setUp(flutterEngine.dartExecutor.binaryMessenger, PlaceApiImpl(applicationContext))
        PermissionsApi.setUp(flutterEngine.dartExecutor.binaryMessenger, Permissions())
        HealthApi.setUp(
            flutterEngine.dartExecutor.binaryMessenger,
            HealthApiImpl(applicationContext) { perms, cb -> requestHealth(perms, cb) },
        )
        StorageApi.setUp(flutterEngine.dartExecutor.binaryMessenger, StorageApiImpl(applicationContext))
        RecorderEventsStreamHandler.register(flutterEngine.dartExecutor.binaryMessenger, RecorderEventBus)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.runsolo/diagnostics").setMethodCallHandler { call, result ->
            if (call.method == "exitTail") result.success(DiagnosticsFiles.exitTail(applicationContext)) else result.notImplemented()
        }
        // Home's Health score chip: is Health Supreme here (the manifest's <queries>), and open it.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.runsupreme/health_app").setMethodCallHandler { call, result ->
            when (call.method) {
                // Sibling signal to Health Supreme: acked at once, the provider call runs on
                // a worker; an absent provider is a no-op. No package lookup on this thread.
                "signal" -> {
                    val args = call.arguments as? Map<*, *>
                    if (args != null) SiblingSignal.send(applicationContext, args)
                    result.success(args != null)
                }
                // Health Supreme's cached readiness brief (read-only), or null.
                "readinessBrief" -> ReadinessBrief.fetch(applicationContext) { result.success(it) }
                // "Use Health Supreme for strap HR": the toggle's state (off the main thread), and the user's choice.
                "liveHrState" -> {
                    // One process-wide FIFO worker: replies keep the order of the questions and nothing holds the Activity.
                    app.runsolo.ble.HsLiveHrState.fetch(applicationContext, hsPrefs()) { result.success(it) }
                }
                "setLiveHrOverride" -> {
                    app.runsolo.ble.HsLiveHrSetting.setOverride(hsPrefs(), call.arguments as? Boolean)
                    recorder.refreshStrapHunt()
                    result.success(null)
                }
                // A typed healthsupreme:// link; false when Health has no activity for it
                // (an older Health), so Dart falls back to the plain launcher.
                "openLink" -> result.success(openHealthLink(call.arguments as? String))
                "installed" -> result.success(packageManager.getLaunchIntentForPackage(HEALTH_PACKAGE) != null)
                "open" -> try {
                    val launch = packageManager.getLaunchIntentForPackage(HEALTH_PACKAGE)
                    if (launch != null) startActivity(launch)
                    result.success(null)
                } catch (e: Exception) {
                    result.error("health_app", e.javaClass.simpleName, null)
                }
                else -> result.notImplemented()
            }
        }
        // Ready's "you won't hear coaching" warning: the media stream the cues play on.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.runsolo/audio").setMethodCallHandler { call, result ->
            val audio = getSystemService(AUDIO_SERVICE) as AudioManager
            val stream = AudioManager.STREAM_MUSIC
            try {
                when (call.method) {
                    "mediaVolume" -> result.success(
                        mapOf(
                            "volume" to audio.getStreamVolume(stream),
                            "max" to audio.getStreamMaxVolume(stream),
                            "muted" to audio.isStreamMute(stream),
                        ),
                    )
                    "setPauseMusic" -> {
                        getSharedPreferences(RecorderService.PREFS, MODE_PRIVATE).edit()
                            .putBoolean(RecorderService.PREF_PAUSE_MUSIC, call.arguments as Boolean).apply()
                        result.success(null)
                    }
                    "raiseMediaVolume" -> {
                        audio.adjustStreamVolume(stream, AudioManager.ADJUST_UNMUTE, 0)
                        audio.setStreamVolume(stream, (audio.getStreamMaxVolume(stream) + 1) / 2, AudioManager.FLAG_SHOW_UI)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                // Do Not Disturb can refuse a volume change: the volume keys still work.
                result.error("audio", e.message, null)
            }
        }
        // runsupreme:// links (deep_links_v1): Dart takes a link that opened the app, and is told
        // of one that arrives while it runs. Dart parses and clamps; a link never records.
        linksChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.runsupreme/links").also { ch ->
            ch.setMethodCallHandler { call, result ->
                if (call.method == "take") {
                    linksReady = true
                    result.success(pendingLink)
                    pendingLink = null
                } else {
                    result.notImplemented()
                }
            }
        }
        if (!initialLinkHandled) {
            initialLinkHandled = true
            captureLink(intent, live = false)
        }
        SessionStrainBridge.register(flutterEngine.dartExecutor.binaryMessenger, applicationContext)
        SessionSynthesisBridge.register(flutterEngine.dartExecutor.binaryMessenger, applicationContext)
        handleFinish(intent)
        handleDebugIntent(intent)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        // A recreated activity must not strand an open Health Connect request.
        healthCallback?.let { cb ->
            healthCallback = null
            cb(emptySet())
        }
        linksChannel?.setMethodCallHandler(null)
        linksChannel = null
        linksReady = false
        SessionStrainBridge.unregister(flutterEngine.dartExecutor.binaryMessenger)
        SessionSynthesisBridge.unregister(flutterEngine.dartExecutor.binaryMessenger)
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun onNewIntent(intent: Intent) {
        // Before super: Flutter's delegate reads intent.data in super.onNewIntent.
        captureLink(intent, live = true)
        super.onNewIntent(intent)
        setIntent(intent)
        handleFinish(intent)
        handleDebugIntent(intent)
    }

    private var pendingLink: String? = null
    private var initialLinkHandled = false
    private var linksChannel: MethodChannel? = null

    private fun hsPrefs() = getSharedPreferences(app.runsolo.record.RecorderService.PREFS, MODE_PRIVATE)

    /** Dart has taken its first link (its handler is attached and Start is reachable); until then links queue. */
    private var linksReady = false

    /** A VIEW intent for `runsupreme://`: hand the string to Dart and clear it so a recreate cannot replay it. */
    private fun captureLink(intent: Intent?, live: Boolean) {
        val data = intent?.data ?: return
        if (!LinkIntent.accept(intent.action, data.scheme, intent.flags)) return
        val link = data.toString()
        intent.data = null
        intent.action = null
        if (live && linksReady && linksChannel != null) linksChannel?.invokeMethod("link", link) else pendingLink = link
    }

    /** Opens Health Supreme on a typed link; false when nothing there handles it. */
    private fun openHealthLink(link: String?): Boolean {
        val uri = link?.let { Uri.parse(it) } ?: return false
        if (uri.scheme != "healthsupreme") return false
        return try {
            startActivity(
                Intent(Intent.ACTION_VIEW, uri)
                    .setPackage(HEALTH_PACKAGE)
                    // Health's own task, not an activity inside Run's stack.
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
            true
        } catch (_: Exception) {
            false
        }
    }

    /** The paused notification's tap: the run pauses (if not yet) and the app opens its finish screen (`finishRequests`). */
    private fun handleFinish(intent: Intent?) {
        if (intent?.action != ACTION_FINISH) return
        intent.action = null // a recreated activity must not pause again
        RecorderService.session?.requestFinish()
    }

    /**
     * Debug builds only (plan §12 replay mode + the CI lifecycle test). Extras:
     *  - `runsolo.replay=<fixture>` [`runsolo.speed=<x>`] [`runsolo.mode=intervals|laps|free`]: start a replay run now.
     *  - `runsolo.kind=<kind>` (I5): replay that [ReplayScenarios] kind with its own mode and session
     *    (`runsolo.replay` and `runsolo.mode` are then ignored).
     *  - `runsolo.lapEveryMs=<n>`: press a notification LAP every n ms of wall time while recording
     *    (Laps mode; in Free mode the presses must be ignored and logged as `lapIgnored`).
     *  - `runsolo.recover=true`: run recover(); resume the newest readable orphan, else finalise it.
     *  - `runsolo.stopAfterMs=<n>`: stop the run after n ms (used after recover).
     * Everything is logged under the `RunSolo/debug` tag for the emulator script.
     */
    private fun handleDebugIntent(intent: Intent?) {
        if (!BuildConfig.REPLAY_ENABLED || intent == null || !::recorder.isInitialized) return
        val kind = intent.getStringExtra("runsolo.kind")
        val scenario = kind?.let { ReplayScenarios.create(it) }
        if (kind != null && scenario == null) Log.w(DEBUG_TAG, "startReplay kind=$kind: no such kind (${ReplayScenarios.KINDS})")
        val fixture = if (scenario != null) ReplayRunner.KIND_PREFIX + kind else intent.getStringExtra("runsolo.replay")
        val recover = intent.getBooleanExtra("runsolo.recover", false)
        val stopAfter = intent.getLongExtra("runsolo.stopAfterMs", -1)
        val lapEvery = intent.getLongExtra("runsolo.lapEveryMs", -1)
        if (fixture == null && !recover && stopAfter < 0 && lapEvery < 0) return
        val main = Handler(Looper.getMainLooper())
        main.post {
            if (fixture != null) {
                val speed = intent.getFloatExtra("runsolo.speed", 10f).toDouble() // `am start --ef`
                val modeName = intent.getStringExtra("runsolo.mode") ?: "intervals"
                val mode = scenario?.mode?.toPigeon() ?: RecordMode.values().firstOrNull { EventTraceName.dart(it) == modeName } ?: RecordMode.INTERVALS
                // Intervals replays run the standard Norwegian 4x4 (the lifecycle test's timeline); a kind brings its own session.
                val spec = when {
                    scenario != null -> scenario.spec?.toPigeon()
                    mode == RecordMode.INTERVALS -> app.runsolo.core.model.SessionSpec.norwegian4x4().toPigeon()
                    else -> null
                }
                val r = recorder.startReplay(mode, spec, Units.KM, ReplayConfig(fixture, speed))
                Log.i(DEBUG_TAG, "startReplay fixture=$fixture kind=$kind mode=${EventTraceName.dart(mode)} speed=$speed → runId=${r.runId} error=${r.error}")
            }
            if (lapEvery > 0) {
                val press = object : Runnable {
                    override fun run() {
                        val st = recorder.status()
                        if (st.state == app.runsolo.platform.RecorderState.IDLE) return
                        recorder.lap(LapSource.NOTIFICATION)
                        Log.i(DEBUG_TAG, "debug lap pressed at ${st.elapsedMs} ms (mode=${EventTraceName.dart(st.mode)})")
                        main.postDelayed(this, lapEvery)
                    }
                }
                main.postDelayed(press, lapEvery)
            }
            if (recover) {
                val orphans = recorder.recover()
                Log.i(DEBUG_TAG, "recover count=${orphans.size} ${orphans.joinToString { "${it.runId}(readable=${it.readable},age=${it.lastLineAgeMs},elapsed=${it.elapsedMs})" }}")
                val newest = orphans.firstOrNull { it.readable }
                if (newest != null) {
                    val diag = recorder.exitDiagnosis(newest.runId)
                    Log.i(DEBUG_TAG, "exitDiagnosis runId=${newest.runId} reason=${diag.reason} desc=${diag.description}")
                    val r = recorder.resumeRecovered(newest.runId)
                    Log.i(DEBUG_TAG, "resumeRecovered runId=${r.runId} error=${r.error}")
                }
                for (o in orphans.drop(if (newest != null) 1 else 0)) {
                    Log.i(DEBUG_TAG, "finalise runId=${o.runId} → ${recorder.finalise(o.runId)}")
                }
            }
            if (stopAfter >= 0) {
                main.postDelayed({
                    val id = recorder.stop()
                    Log.i(DEBUG_TAG, "stop → runId=$id files=${recorder.listRunFiles()}")
                }, stopAfter)
            }
        }
    }

    // ---- PermissionsApi (needs the Activity for prompts and result callbacks) ----

    inner class Permissions : PermissionsApi {
        private fun granted(p: String) = ContextCompat.checkSelfPermission(this@MainActivity, p) == PackageManager.PERMISSION_GRANTED

        override fun permissionStatus(): PermissionStatus {
            val fine = granted(Manifest.permission.ACCESS_FINE_LOCATION)
            val coarse = granted(Manifest.permission.ACCESS_COARSE_LOCATION)
            val lm = getSystemService(LOCATION_SERVICE) as LocationManager
            val pm = getSystemService(POWER_SERVICE) as PowerManager
            val bluetooth = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                granted(Manifest.permission.BLUETOOTH_SCAN) && granted(Manifest.permission.BLUETOOTH_CONNECT)
            } else {
                true
            }
            return PermissionStatus(
                fineLocation = fine,
                approximateOnly = coarse && !fine,
                locationEnabled = lm.isLocationEnabled,
                notifications = NotificationManagerCompat.from(this@MainActivity).areNotificationsEnabled(),
                bluetooth = bluetooth,
                batteryUnrestricted = pm.isIgnoringBatteryOptimizations(packageName),
                gmsAvailable = LocationSource.gmsAvailable(this@MainActivity),
            )
        }

        override fun requestPermission(kind: PermissionKind, callback: (Result<Boolean>) -> Unit) {
            when (kind) {
                PermissionKind.LOCATION -> {
                    if (granted(Manifest.permission.ACCESS_FINE_LOCATION)) {
                        ensureLocationEnabled(callback)
                    } else {
                        ask(REQ_LOCATION, arrayOf(Manifest.permission.ACCESS_FINE_LOCATION, Manifest.permission.ACCESS_COARSE_LOCATION)) { r ->
                            if (r.getOrDefault(false)) ensureLocationEnabled(callback) else callback(r)
                        }
                    }
                }
                PermissionKind.NOTIFICATIONS -> {
                    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
                        callback(Result.success(NotificationManagerCompat.from(this@MainActivity).areNotificationsEnabled()))
                    } else {
                        ask(REQ_NOTIFICATIONS, arrayOf(Manifest.permission.POST_NOTIFICATIONS), callback)
                    }
                }
                PermissionKind.BLUETOOTH -> {
                    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) {
                        callback(Result.success(true))
                    } else {
                        ask(REQ_BLUETOOTH, arrayOf(Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT), callback)
                    }
                }
            }
        }

        override fun openBatterySettings() {
            // The one allowed Settings deep link (plan §10): the app's own battery page, never
            // REQUEST_IGNORE_BATTERY_OPTIMIZATIONS.
            val intents = listOf(
                Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")),
                Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS),
            )
            for (i in intents) {
                try {
                    startActivity(i)
                    return
                } catch (_: Exception) {
                }
            }
        }

        override fun openAppSettings() {
            try {
                startActivity(Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.parse("package:$packageName")))
            } catch (_: Exception) {
            }
        }

        override fun setKeepScreenOn(enabled: Boolean) {
            val w = window ?: return
            if (enabled) w.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON) else w.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        }

        override fun volumeKeyLapsSupported(): Boolean = LapInput.SUPPORTED
    }

    private fun ask(code: Int, permissions: Array<String>, callback: (Result<Boolean>) -> Unit) {
        if (permissions.all { ContextCompat.checkSelfPermission(this, it) == PackageManager.PERMISSION_GRANTED }) {
            callback(Result.success(true))
            return
        }
        permissionCallbacks[code]?.invoke(Result.success(false))
        permissionCallbacks[code] = callback
        requestPermissions(permissions, code)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == REQ_HEALTH) {
            val cb = healthCallback ?: return
            healthCallback = null
            cb(permissions.filterIndexed { i, _ -> grantResults.getOrNull(i) == PackageManager.PERMISSION_GRANTED }.toSet())
            return
        }
        val cb = permissionCallbacks.remove(requestCode) ?: return
        val fineIndex = permissions.indexOf(Manifest.permission.ACCESS_FINE_LOCATION)
        val ok = if (requestCode == REQ_LOCATION && fineIndex >= 0) {
            grantResults[fineIndex] == PackageManager.PERMISSION_GRANTED // approximate-only counts as not granted (W10)
        } else {
            grantResults.isNotEmpty() && grantResults.all { it == PackageManager.PERMISSION_GRANTED }
        }
        cb(Result.success(ok))
    }

    /** System "turn on location" dialog via SettingsClient (allowed); resolves true when location is on. */
    private fun ensureLocationEnabled(callback: (Result<Boolean>) -> Unit) {
        val lm = getSystemService(LOCATION_SERVICE) as LocationManager
        if (lm.isLocationEnabled) {
            callback(Result.success(true))
            return
        }
        if (!LocationSource.gmsAvailable(this)) {
            callback(Result.success(false))
            return
        }
        val req = LocationSettingsRequest.Builder()
            .addLocationRequest(LocationRequest.Builder(Priority.PRIORITY_HIGH_ACCURACY, 1000L).build())
            .build()
        LocationServices.getSettingsClient(this).checkLocationSettings(req)
            .addOnSuccessListener { callback(Result.success(true)) }
            .addOnFailureListener { e ->
                if (e is ResolvableApiException) {
                    permissionCallbacks[REQ_LOCATION_SETTINGS]?.invoke(Result.success(false))
                    permissionCallbacks[REQ_LOCATION_SETTINGS] = callback
                    try {
                        e.startResolutionForResult(this, REQ_LOCATION_SETTINGS)
                    } catch (_: Exception) {
                        permissionCallbacks.remove(REQ_LOCATION_SETTINGS)
                        callback(Result.success(false))
                    }
                } else {
                    callback(Result.success(false))
                }
            }
    }

    /** Health Connect's own permission screen; answers the permissions granted afterwards. */
    private fun requestHealth(permissions: Set<String>, callback: (Set<String>) -> Unit) {
        if (healthCallback != null) {
            // A screen is already open: answer this caller, keep the first callback for the real result.
            callback(emptySet())
            return
        }
        healthCallback = callback
        try {
            if (Build.VERSION.SDK_INT >= 34) {
                // Android 14+: Health Connect permissions are runtime permissions. The client's contract
                // builds an androidx REQUEST_PERMISSIONS intent there, which only a ComponentActivity's
                // result registry can launch; this is a plain FlutterActivity, so ask the platform.
                requestPermissions(permissions.toTypedArray(), REQ_HEALTH)
            } else {
                startActivityForResult(healthContract.createIntent(this, permissions), REQ_HEALTH)
            }
        } catch (e: Exception) {
            Log.w("RunSolo/health", "permission request failed: ${e.javaClass.simpleName}")
            healthCallback = null
            callback(emptySet())
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == REQ_HEALTH) {
            val cb = healthCallback ?: return
            healthCallback = null
            cb(try { healthContract.parseResult(resultCode, data) } catch (_: Exception) { emptySet() })
            return
        }
        if (requestCode == REQ_LOCATION_SETTINGS) {
            val cb = permissionCallbacks.remove(REQ_LOCATION_SETTINGS) ?: return
            val lm = getSystemService(LOCATION_SERVICE) as LocationManager
            cb(Result.success(lm.isLocationEnabled))
        }
    }

    companion object {
        /** The notification's "Stop" (see [handleFinish]). */
        const val ACTION_FINISH = "app.runsolo.action.FINISH"
        private const val DEBUG_TAG = "RunSolo/debug"
        private const val KEY_INITIAL_LINK_HANDLED = "runsupreme.initialLinkHandled"
        private const val HEALTH_PACKAGE = SessionStrainAllowlist.HS_PACKAGE
        private const val REQ_LOCATION = 41
        private const val REQ_NOTIFICATIONS = 42
        private const val REQ_BLUETOOTH = 43
        private const val REQ_LOCATION_SETTINGS = 44
        private const val REQ_HEALTH = 45
    }
}
