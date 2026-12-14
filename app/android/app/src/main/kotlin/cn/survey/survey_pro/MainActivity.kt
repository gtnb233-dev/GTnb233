package cn.survey.survey_pro

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.app.UiModeManager
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothSocket
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Rect
import android.hardware.display.DisplayManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.view.Choreographer
import android.view.Display
import android.view.Surface
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.view.ViewGroup
import android.view.Window
import android.view.WindowManager
import androidx.annotation.ColorInt
import androidx.core.content.ContextCompat
import androidx.core.view.WindowCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.BufferedReader
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStreamReader
import java.util.UUID
import java.util.concurrent.Executors
import kotlin.math.roundToInt

/// Platform bridges for Survey GT:
/// - `survey/theme`: Android 12+ Material You wallpaper accent color (`accentColor`)
/// - `survey/files`: SAF document picker (`pickDocument`), MediaStore gallery save (`savePngToGallery`) & system share (`shareImageUri`)
class MainActivity : FlutterActivity() {

    companion object {
        private const val kSurveyThemeChannel = "survey/theme"
        private const val kSurveyFilesChannel = "survey/files"
        private const val kSurveyGnssChannel = "survey/gnss"
        private const val REQUEST_PICK_DOCUMENT = 4102
        private const val REQUEST_GNSS_CONNECT = 4103
        private const val MAX_GGA_AGE_MS = 10_000L
        private const val MAX_DOCUMENT_BYTES = 16 * 1024 * 1024
        // Android 15+ (API 35) View.REQUESTED_FRAME_RATE_CATEGORY_HIGH = -4.0f
        private const val VIEW_FRAME_RATE_CATEGORY_HIGH = -4.0f
        private val SPP_UUID: UUID = UUID.fromString("00001101-0000-1000-8000-00805F9B34FB")
        private val setRequestedFrameRateMethod by lazy {
            runCatching {
                View::class.java.getMethod(
                    "setRequestedFrameRate",
                    Float::class.javaPrimitiveType,
                )
            }.getOrNull()
        }
        private val setFrameRateBoostOnTouchMethod by lazy {
            runCatching {
                Window::class.java.getMethod(
                    "setFrameRateBoostOnTouchEnabled",
                    Boolean::class.javaPrimitiveType,
                )
            }.getOrNull()
        }
    }

    private var pendingPickDocumentResult: MethodChannel.Result? = null
    private var pendingReceiverList: MethodChannel.Result? = null
    private var fullscreenBackGesture = false
    private var themeChannel: MethodChannel? = null
    private var displayManager: DisplayManager? = null
    private var lastReportedRefreshRate = 0.0
    private var targetFrameRateHz = 0f
    private var forceMaxRefreshRate = true
    private var preferredModeCapHz: Float? = null
    private var fallbackProbeToken = 0
    private var boundSurfaceHolder: SurfaceHolder? = null
    private var lastExclusionRects: List<Rect>? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private val surfaceFrameRateCallback = object : SurfaceHolder.Callback {
        override fun surfaceCreated(holder: SurfaceHolder) {
            applySurfaceFrameRate(holder.surface, targetFrameRateHz)
        }

        override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {
            applySurfaceFrameRate(holder.surface, targetFrameRateHz)
        }

        override fun surfaceDestroyed(holder: SurfaceHolder) {}
    }
    private val displayListener = object : DisplayManager.DisplayListener {
        override fun onDisplayAdded(displayId: Int) {}
        override fun onDisplayRemoved(displayId: Int) {}
        override fun onDisplayChanged(displayId: Int) {
            val active = currentActivityDisplay() ?: return
            if (displayId == active.displayId) {
                // 仅同步回报实时刷新率给 Flutter，不再在 onDisplayChanged 中重复写 window.attributes，
                // 避免 LTPO / HyperOS 动态调频时触发模式切换反馈抖动。
                val liveHz = active.refreshRate.toDouble()
                mainHandler.post { notifyRefreshRateIfChanged(liveHz) }
            }
        }
    }
    private val gnssExecutor = Executors.newSingleThreadExecutor()
    private val gnssReader = Executors.newSingleThreadExecutor()
    private val gnssLock = Any()
    @Volatile
    private var gnssSocket: BluetoothSocket? = null
    @Volatile
    private var gnssDeviceName: String? = null
    @Volatile
    private var latestGga: Pair<Long, String>? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Android 10-17 统一启用 Edge-to-Edge 全面屏绘制，交由 Flutter SafeArea 精确避让系统栏。
        WindowCompat.setDecorFitsSystemWindows(window, false)
        displayManager = (getSystemService(Context.DISPLAY_SERVICE) as? DisplayManager)?.also {
            it.registerDisplayListener(displayListener, mainHandler)
        }
        syncDisplayRefreshRate()
        window?.decorView?.post { bindFlutterSurfaceFrameRate() }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return
        val content = findViewById<View>(android.R.id.content)
        content.addOnLayoutChangeListener { view, _, _, _, _, _, _, _, _ ->
            updateBackGestureExclusion(view)
        }
    }

    override fun onResume() {
        super.onResume()
        notifyRefreshRateIfChanged(syncDisplayRefreshRate())
        window?.decorView?.post { bindFlutterSurfaceFrameRate() }
        window?.decorView?.postDelayed({ bindFlutterSurfaceFrameRate() }, 280L)
    }

    override fun onFlutterUiDisplayed() {
        super.onFlutterUiDisplayed()
        // FlutterSurfaceView 仅在引擎首帧绘制前后才完成挂载，必须在此补绑并重申原生高刷投票。
        notifyRefreshRateIfChanged(syncDisplayRefreshRate())
        bindFlutterSurfaceFrameRate()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) {
            notifyRefreshRateIfChanged(syncDisplayRefreshRate())
            bindFlutterSurfaceFrameRate()
        }
    }

    private fun currentActivityDisplay(): Display? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            display
        } else {
            @Suppress("DEPRECATION")
            windowManager.defaultDisplay
        }
    }

    private fun findFirstSurfaceView(view: View?): SurfaceView? {
        if (view is SurfaceView) return view
        if (view is ViewGroup) {
            for (i in 0 until view.childCount) {
                val found = findFirstSurfaceView(view.getChildAt(i))
                if (found != null) return found
            }
        }
        return null
    }

    private fun applySurfaceFrameRate(surface: Surface?, hz: Float) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) return
        if (surface == null || !surface.isValid) return
        val rate = if (forceMaxRefreshRate && hz.isFinite() && hz >= 30f) hz else 0f
        runCatching {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                // 交互式 UI 一律使用 DEFAULT 兼容性，避免 FIXED_SOURCE（ExactOrMultiple）
                // 在 120Hz/165Hz 混频面板上被 SurfaceFlinger 插入节拍掉帧。
                surface.setFrameRate(
                    rate,
                    Surface.FRAME_RATE_COMPATIBILITY_DEFAULT,
                    Surface.CHANGE_FRAME_RATE_ONLY_IF_SEAMLESS,
                )
            } else {
                surface.setFrameRate(rate, Surface.FRAME_RATE_COMPATIBILITY_DEFAULT)
            }
        }
    }

    private fun applyWindowTouchBoost(enable: Boolean) {
        if (Build.VERSION.SDK_INT < 35) return
        val w = window ?: return
        runCatching {
            setFrameRateBoostOnTouchMethod?.invoke(w, enable)
        }
    }

    private fun applyViewRequestedFrameRate(view: View?, highPriority: Boolean) {
        if (Build.VERSION.SDK_INT < 35 || view == null) return
        // 部分 Android 15-17 高刷设备（如 165Hz 平板）将 CATEGORY_HIGH 映射为 90Hz，
        // 若面板本身支持 >95Hz，改为申请原生目标刷或释放限制（NaN）以避免被反锁 90Hz。
        val activeHz = currentActivityDisplay()?.refreshRate ?: 60f
        val rate = if (!highPriority) {
            Float.NaN
        } else if (forceMaxRefreshRate && targetFrameRateHz > 95f) {
            targetFrameRateHz
        } else if (activeHz > 95f) {
            Float.NaN
        } else {
            VIEW_FRAME_RATE_CATEGORY_HIGH
        }
        runCatching {
            setRequestedFrameRateMethod?.invoke(view, rate)
            view.invalidate()
        }
    }

    private fun bindFlutterSurfaceFrameRate() {
        val powerManager = getSystemService(Context.POWER_SERVICE) as? PowerManager
        val highPriority = powerManager?.isPowerSaveMode != true
        applyWindowTouchBoost(highPriority)
        val root = window?.decorView
        val sv = findFirstSurfaceView(root)
        applyViewRequestedFrameRate(root, highPriority)
        applyViewRequestedFrameRate(findViewById(android.R.id.content), highPriority)
        if (sv != null) {
            applyViewRequestedFrameRate(sv, highPriority)
            applyViewRequestedFrameRate(sv.parent as? View, highPriority)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                val holder = sv.holder
                if (holder != null) {
                    if (boundSurfaceHolder !== holder) {
                        boundSurfaceHolder?.removeCallback(surfaceFrameRateCallback)
                        boundSurfaceHolder = holder
                        holder.addCallback(surfaceFrameRateCallback)
                    }
                    applySurfaceFrameRate(holder.surface, targetFrameRateHz)
                }
            }
        }
    }

    /// 针对 ColorOS / Oplus 等高刷白名单机型：若非白名单应用强设 165Hz modeId 被系统拒批回落 60Hz，
    /// 通过 Choreographer 采样 6 次连续 VSync 间隔实测实际节拍；若跌回 <=66Hz 自动回落至下一档高刷（如 144/120Hz）。
    private fun scheduleHighRefreshFallbackProbe(
        attemptedHz: Float,
        sameResModes: List<Display.Mode>,
    ) {
        if (!forceMaxRefreshRate || attemptedHz <= 120.5f) return
        val lowerHighModes = sameResModes
            .filter { it.refreshRate < attemptedHz - 0.5f && it.refreshRate > 66f }
            .sortedByDescending { it.refreshRate }
        if (lowerHighModes.isEmpty()) return

        val token = ++fallbackProbeToken
        mainHandler.postDelayed({
            if (token != fallbackProbeToken || isFinishing || isDestroyed || !forceMaxRefreshRate) {
                return@postDelayed
            }
            val choreographer = Choreographer.getInstance()
            val timestamps = ArrayList<Long>(7)
            val callback = object : Choreographer.FrameCallback {
                override fun doFrame(frameTimeNanos: Long) {
                    if (token != fallbackProbeToken || isFinishing || isDestroyed) return
                    timestamps.add(frameTimeNanos)
                    if (timestamps.size < 7) {
                        choreographer.postFrameCallback(this)
                        return
                    }
                    val totalNs = timestamps.last() - timestamps.first()
                    if (totalNs <= 0L) return
                    val measuredHz = ((timestamps.size - 1) * 1_000_000_000.0) / totalNs.toDouble()
                    if (measuredHz <= 66.0) {
                        preferredModeCapHz = lowerHighModes.first().refreshRate
                        notifyRefreshRateIfChanged(syncDisplayRefreshRate())
                    }
                }
            }
            choreographer.postFrameCallback(callback)
        }, 550L)
    }

    /// 帧率同步策略：
    /// 1) 省电模式下释放强制刷新率锁并关闭触摸提频；
    /// 2) forceMaxRefreshRate=false（跟随系统）时清零 preferredDisplayModeId / preferredRefreshRate，
    ///    同时保留 Android 15+/17 触摸提频与 CATEGORY_HIGH，交由系统动态高刷干净调度；
    /// 3) forceMaxRefreshRate=true（原生最高刷）时优先选用同分辨率最高刷新率档位，并在 ColorOS 拒批超高刷时
    ///    经 Choreographer 实测回落至 144/120Hz，避免反锁 60Hz。
    private fun syncDisplayRefreshRate(): Double {
        val activeDisplay = currentActivityDisplay() ?: return 60.0
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.M) {
            return activeDisplay.refreshRate.toDouble()
        }
        val powerManager = getSystemService(Context.POWER_SERVICE) as? PowerManager
        val attrs = window.attributes
        if (powerManager?.isPowerSaveMode == true || !forceMaxRefreshRate) {
            fallbackProbeToken++
            targetFrameRateHz = 0f
            if (attrs.preferredDisplayModeId != 0 || attrs.preferredRefreshRate != 0f) {
                attrs.preferredDisplayModeId = 0
                attrs.preferredRefreshRate = 0f
                window.attributes = attrs
            }
            bindFlutterSurfaceFrameRate()
            return activeDisplay.refreshRate.toDouble()
        }

        val currentMode = activeDisplay.mode
        val sameResModes = activeDisplay.supportedModes.filter {
            it.physicalWidth == currentMode.physicalWidth &&
                it.physicalHeight == currentMode.physicalHeight
        }
        if (sameResModes.size <= 1) {
            targetFrameRateHz = currentMode.refreshRate
            bindFlutterSurfaceFrameRate()
            return currentMode.refreshRate.toDouble()
        }

        val cap = preferredModeCapHz
        val targetMode = if (cap != null) {
            sameResModes
                .filter { it.refreshRate <= cap + 0.5f }
                .maxByOrNull { it.refreshRate }
                ?: sameResModes.maxByOrNull { it.refreshRate }
                ?: currentMode
        } else {
            sameResModes.maxByOrNull { it.refreshRate } ?: currentMode
        }

        targetFrameRateHz = targetMode.refreshRate
        if (attrs.preferredDisplayModeId != targetMode.modeId ||
            kotlin.math.abs(attrs.preferredRefreshRate - targetMode.refreshRate) > 0.1f
        ) {
            attrs.preferredDisplayModeId = targetMode.modeId
            attrs.preferredRefreshRate = targetMode.refreshRate
            window.attributes = attrs
        }
        bindFlutterSurfaceFrameRate()
        scheduleHighRefreshFallbackProbe(targetMode.refreshRate, sameResModes)
        return activeDisplay.refreshRate.toDouble().takeIf { it >= 30.0 }
            ?: targetMode.refreshRate.toDouble()
    }

    private fun notifyRefreshRateIfChanged(hz: Double) {
        if (!hz.isFinite() || hz < 1.0) return
        if (kotlin.math.abs(hz - lastReportedRefreshRate) < 0.2) return
        lastReportedRefreshRate = hz
        themeChannel?.invokeMethod("displayRefreshRateChanged", hz)
    }

    private fun updateBackGestureExclusion(view: View) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return
        val landscape = view.width > view.height
        val next = if ((!fullscreenBackGesture && landscape) || view.height == 0) {
            emptyList()
        } else {
            // Reserve only the middle of the leading edge for Cupertino Back.
            val density = view.resources.displayMetrics.density
            val height = minOf(view.height, (200 * density).roundToInt())
            val top = (view.height - height) / 2
            val width = (20 * density).roundToInt()
            val left = if (view.layoutDirection == View.LAYOUT_DIRECTION_RTL) view.width - width else 0
            listOf(Rect(left, top, left + width, top + height))
        }
        if (lastExclusionRects == next) return
        lastExclusionRects = next
        view.systemGestureExclusionRects = next
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger

        themeChannel = MethodChannel(messenger, kSurveyThemeChannel)
        themeChannel?.setMethodCallHandler { call, result ->
                when (call.method) {
                    "accentColor" -> result.success(systemAccentColor())
                    "displayRefreshRate" -> {
                        val hz = currentActivityDisplay()?.refreshRate?.toDouble() ?: 60.0
                        lastReportedRefreshRate = hz
                        result.success(hz)
                    }
                    "syncDisplayRefreshRate" -> {
                        val forceMaxArg = call.argument<Boolean>("forceMax")
                        if (forceMaxArg != null) {
                            if (forceMaxArg != forceMaxRefreshRate) {
                                preferredModeCapHz = null
                            }
                            forceMaxRefreshRate = forceMaxArg
                        }
                        runOnUiThread {
                            val hz = syncDisplayRefreshRate()
                            lastReportedRefreshRate = hz
                            result.success(hz)
                        }
                    }
                    "setStartupTheme" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                            val mode = when (call.arguments) {
                                "light" -> UiModeManager.MODE_NIGHT_NO
                                "dark" -> UiModeManager.MODE_NIGHT_YES
                                "system" -> UiModeManager.MODE_NIGHT_AUTO
                                else -> {
                                    result.error("INVALID_THEME", null, null)
                                    return@setMethodCallHandler
                                }
                            }
                            // App-local night qualifiers also select the next OS splash.
                            getSystemService(UiModeManager::class.java)?.setApplicationNightMode(mode)
                        }
                        result.success(null)
                    }
                    "setFullscreenBackGesture" -> {
                        fullscreenBackGesture = call.arguments == true
                        updateBackGestureExclusion(findViewById(android.R.id.content))
                        result.success(null)
                    }
                    "setKeepScreenOn" -> {
                        val enabled = (call.arguments as? Boolean) ?: false
                        runOnUiThread {
                            if (enabled) {
                                window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                            } else {
                                window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
                            }
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        MethodChannel(messenger, kSurveyFilesChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "studioHistory" -> {
                        val scope = call.argument<String>("scope") ?: "data_hub"
                        val payload = call.argument<ByteArray>("payload")
                        val id = call.argument<Number>("id")?.toLong()
                        Thread {
                            try {
                                val response = StudioNative.history(this, scope, payload, id)
                                runOnUiThread { result.success(response) }
                            } catch(_: Exception) {
                                runOnUiThread { result.error("STUDIO_DB", "Snapshot failed", null) }
                            }
                        }.start()
                    }
                    "protectConfig", "unprotectConfig" -> {
                        try {
                            result.success(StudioNative.config(call.arguments as ByteArray, call.method == "protectConfig"))
                        } catch (_: Exception) {
                            result.error("KEYSTORE", "Unable to access local vault", null)
                        }
                    }
                    "readPrintedTable" -> StudioNative.read(call.arguments as ByteArray, result)
                    "saveStudio" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        val ext = if (call.argument<String>("ext")=="xlsx") "xlsx" else "sgt"
                        if (bytes == null) result.error("INPUT", "No content", null)
                        else Thread {
                            try {
                                val name = StudioNative.save(this, bytes, ext)
                                runOnUiThread { result.success(name) }
                            } catch (_: Exception) {
                                runOnUiThread { result.error("WRITE", "Cannot save file", null) }
                            }
                        }.start()
                    }
                    "savePngToGallery" -> {
                        val bytes = call.argument<ByteArray>("bytes")
                        val rawFilename = call.argument<String>("filename")
                            ?.trim()
                            ?.substringAfterLast('/')
                            ?.substringAfterLast('\\')
                            ?.takeIf { it.isNotBlank() && it != "." && it != ".." }
                            ?: "survey_pro.png"
                        val rawAlbum = call.argument<String>("album")
                            ?.trim()
                            ?.replace("..", "")
                            ?.trim('/', '\\')
                            ?.takeIf { it.isNotBlank() }
                            ?: "SurveyPro"
                        if (bytes == null || bytes.isEmpty()) {
                            result.error("INVALID_ARGS", "PNG bytes must not be empty", null)
                            return@setMethodCallHandler
                        }
                        try {
                            val saved = savePngToMediaStore(bytes, rawFilename, rawAlbum)
                            result.success(saved)
                        } catch (e: Exception) {
                            result.error("SAVE_FAILED", e.message, null)
                        }
                    }

                    "shareImageUri" -> {
                        val uriStr = call.argument<String>("uri")
                        val subject = call.argument<String>("subject")
                        val mimeType = call.argument<String>("mimeType")
                            ?.takeIf { it.isNotBlank() } ?: "image/png"
                        if (uriStr.isNullOrBlank()) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        val ok = shareContentUri(uriStr, subject, mimeType)
                        result.success(ok)
                    }

                    "pickDocument" -> {
                        if (pendingPickDocumentResult != null) {
                            result.error(
                                "PICKER_BUSY",
                                "A document picker request is already active",
                                null,
                            )
                            return@setMethodCallHandler
                        }
                        pendingPickDocumentResult = result
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                            putExtra(
                                Intent.EXTRA_MIME_TYPES,
                                arrayOf(
                                    "text/plain",
                                    "text/csv",
                                    "text/comma-separated-values",
                                    "application/csv",
                                    "application/dxf",
                                    "image/vnd.dxf",
                                    "application/octet-stream",
                                    "*/*",
                                ),
                            )
                        }
                        try {
                            @Suppress("DEPRECATION")
                            startActivityForResult(intent, REQUEST_PICK_DOCUMENT)
                        } catch (e: Exception) {
                            pendingPickDocumentResult = null
                            result.error("PICKER_FAILED", e.message, null)
                        }
                    }

                    else -> result.notImplemented()
                }
            }

        MethodChannel(messenger, kSurveyGnssChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isAvailable" -> result.success(gnssSocket?.isConnected == true)
                    "pairedReceivers" -> listReceiversWithPermission(result)
                    "connect" -> {
                        val address = call.argument<String>("deviceAddress")
                        gnssExecutor.execute {
                            val ok = !address.isNullOrBlank() && connectGnssSpp(address)
                            runOnUiThread { result.success(ok) }
                        }
                    }
                    "disconnect" -> {
                        disconnectGnssSpp()
                        result.success(null)
                    }
                    "readLatestGga" -> {
                        result.success(synchronized(gnssLock) {
                            val connected = gnssSocket?.isConnected == true
                            val fresh = latestGga?.takeIf {
                                connected && SystemClock.elapsedRealtime() - it.first <= MAX_GGA_AGE_MS
                            }
                            mapOf(
                                "connected" to connected,
                                "simulated" to false,
                                "deviceName" to gnssDeviceName,
                                "rawGga" to fresh?.second,
                            )
                        })
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != REQUEST_GNSS_CONNECT) return
        val pending = pendingReceiverList
        pendingReceiverList = null
        pending?.success(pairedReceivers())
    }

    override fun onDestroy() {
        fallbackProbeToken++
        mainHandler.removeCallbacksAndMessages(null)
        boundSurfaceHolder?.removeCallback(surfaceFrameRateCallback)
        boundSurfaceHolder = null
        displayManager?.unregisterDisplayListener(displayListener)
        displayManager = null
        themeChannel = null
        pendingReceiverList?.success(emptyList<Map<String, String>>())
        pendingReceiverList = null
        gnssExecutor.shutdownNow()
        disconnectGnssSpp()
        gnssReader.shutdownNow()
        super.onDestroy()
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQUEST_PICK_DOCUMENT) {
            val pending = pendingPickDocumentResult
            pendingPickDocumentResult = null
            if (pending == null) return
            val uri = data?.data
            if (resultCode != Activity.RESULT_OK || uri == null) {
                pending.success(null)
                return
            }
            try {
                val fileName = queryDisplayName(uri)
                val bytes = readUriBytes(uri, MAX_DOCUMENT_BYTES)
                pending.success(
                    mapOf(
                        "name" to fileName,
                        "bytes" to bytes,
                    ),
                )
            } catch (e: Exception) {
                pending.error("READ_FAILED", e.message, null)
            }
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    private fun queryDisplayName(uri: Uri): String {
        val queried = runCatching {
            contentResolver.query(
                uri,
                arrayOf(OpenableColumns.DISPLAY_NAME),
                null,
                null,
                null,
            )?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (idx >= 0) cursor.getString(idx) else null
                } else {
                    null
                }
            }
        }.getOrNull()
        if (!queried.isNullOrBlank()) return queried
        return uri.lastPathSegment
            ?.substringAfterLast('/')
            ?.takeIf { it.isNotBlank() }
            ?: "document"
    }

    private fun readUriBytes(uri: Uri, maxBytes: Int): ByteArray {
        val stream = contentResolver.openInputStream(uri)
            ?: throw IOException("Failed to open document input stream")
        return stream.use { input ->
            val buffer = ByteArrayOutputStream()
            val chunk = ByteArray(8192)
            var total = 0
            while (true) {
                val read = input.read(chunk)
                if (read < 0) break
                total += read
                if (total > maxBytes) {
                    throw IOException("Selected document exceeds 16 MB limit")
                }
                buffer.write(chunk, 0, read)
            }
            buffer.toByteArray()
        }
    }

    private fun savePngToMediaStore(
        bytes: ByteArray,
        filename: String,
        album: String,
    ): Map<String, String> {
        val relativePath = "${Environment.DIRECTORY_PICTURES}/$album"
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, filename)
            put(MediaStore.Images.Media.MIME_TYPE, "image/png")
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                put(MediaStore.Images.Media.RELATIVE_PATH, relativePath)
                put(MediaStore.Images.Media.IS_PENDING, 1)
            }
        }
        val resolver = applicationContext.contentResolver
        val uri = resolver.insert(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, values)
            ?: throw IOException("Failed to create MediaStore record")
        try {
            resolver.openOutputStream(uri)?.use { out ->
                out.write(bytes)
                out.flush()
            } ?: throw IOException("Failed to open MediaStore output stream")

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                val done = ContentValues().apply {
                    put(MediaStore.Images.Media.IS_PENDING, 0)
                }
                resolver.update(uri, done, null, null)
            }
        } catch (e: Exception) {
            runCatching { resolver.delete(uri, null, null) }
            throw e
        }
        return mapOf(
            "uri" to uri.toString(),
            "displayPath" to "Pictures/$album/$filename",
        )
    }

    private fun shareContentUri(uriStr: String, subject: String?, mimeType: String): Boolean {
        return runCatching {
            val uri = Uri.parse(uriStr)
            if (uri.scheme != "content") return false
            val intent = Intent(Intent.ACTION_SEND).apply {
                type = mimeType
                putExtra(Intent.EXTRA_STREAM, uri)
                if (!subject.isNullOrBlank()) {
                    putExtra(Intent.EXTRA_SUBJECT, subject)
                }
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            val chooser = Intent.createChooser(intent, subject)
            chooser.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            startActivity(chooser)
            true
        }.getOrDefault(false)
    }

    @ColorInt
    private fun systemAccentColor(): Int? {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return null
        val candidates = intArrayOf(
            android.R.color.system_accent1_500,
            android.R.color.system_accent1_400,
            android.R.color.system_accent1_600,
        )
        for (id in candidates) {
            val color = runCatching {
                ContextCompat.getColor(this, id)
            }.getOrNull()
            if (color != null && color != 0) return color
        }
        return null
    }

    private fun hasBluetoothConnectPermission(): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.S) return true
        return ContextCompat.checkSelfPermission(
            this,
            Manifest.permission.BLUETOOTH_CONNECT,
        ) == PackageManager.PERMISSION_GRANTED
    }

    private fun bluetoothAdapter(): BluetoothAdapter? {
        val manager = getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager
        return manager?.adapter
    }

    private fun listReceiversWithPermission(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && !hasBluetoothConnectPermission()) {
            if (pendingReceiverList != null) {
                result.success(emptyList<Map<String, String>>())
                return
            }
            pendingReceiverList = result
            requestPermissions(arrayOf(Manifest.permission.BLUETOOTH_CONNECT), REQUEST_GNSS_CONNECT)
            return
        }
        result.success(pairedReceivers())
    }

    @SuppressLint("MissingPermission")
    private fun pairedReceivers(): List<Map<String, String>> {
        if (!hasBluetoothConnectPermission()) return emptyList()
        return runCatching {
            bluetoothAdapter()?.bondedDevices.orEmpty().map {
                mapOf("address" to it.address, "name" to (it.name ?: it.address))
            }.sortedBy { it["name"] }
        }.getOrDefault(emptyList())
    }

    @SuppressLint("MissingPermission")
    private fun connectGnssSpp(deviceAddress: String): Boolean {
        if (!hasBluetoothConnectPermission()) return false
        val adapter = bluetoothAdapter() ?: return false
        val socket = runCatching {
            val target = adapter.bondedDevices.orEmpty()
                .firstOrNull { it.address.equals(deviceAddress, ignoreCase = true) }
                ?: return false
            val name = target.name ?: target.address
            val created = target.createRfcommSocketToServiceRecord(SPP_UUID)
            disconnectGnssSpp()
            synchronized(gnssLock) {
                if (gnssExecutor.isShutdown) {
                    created.close()
                    return false
                }
                gnssSocket = created
                gnssDeviceName = name
            }
            created
        }.getOrElse { return false }
        return runCatching {
            socket.connect()
            gnssReader.execute { readGnssStream(socket) }
            true
        }.getOrElse {
            disconnectGnssSpp(socket)
            false
        }
    }

    private fun readGnssStream(socket: BluetoothSocket) {
        runCatching {
            val reader = BufferedReader(InputStreamReader(socket.inputStream, Charsets.US_ASCII))
            while (socket.isConnected) {
                val line = reader.readLine() ?: break
                val trimmed = line.trim()
                if (trimmed.startsWith("\$GPGGA", ignoreCase = true) ||
                    trimmed.startsWith("\$GNGGA", ignoreCase = true)
                ) {
                    synchronized(gnssLock) {
                        if (gnssSocket === socket) {
                            latestGga = SystemClock.elapsedRealtime() to trimmed
                        }
                    }
                }
            }
        }
        disconnectGnssSpp(socket)
    }

    private fun disconnectGnssSpp(expected: BluetoothSocket? = null) {
        val socket = synchronized(gnssLock) {
            if (expected != null && gnssSocket !== expected) return
            val current = gnssSocket
            gnssSocket = null
            gnssDeviceName = null
            latestGga = null
            current
        }
        runCatching { socket?.close() }
    }
}
