package dev.whittle.whittle

import android.Manifest
import android.app.Activity
import android.content.ContentUris
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.database.Cursor
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.ImageDecoder
import android.media.MediaMetadataRetriever
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.provider.Settings
import android.util.Size
import android.webkit.MimeTypeMap
import androidx.annotation.RequiresApi
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.documentfile.provider.DocumentFile
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicLong

class WhittleStorageBridge(
    private val activity: Activity,
    messenger: BinaryMessenger
) : MethodChannel.MethodCallHandler {

    companion object {
        private const val CHANNEL = "dev.whittle/storage"
        private const val REQ_PICK_TREE = 4101
        private const val REQ_MEDIA_PERMS = 4102
        private const val REQ_TRASH_MEDIA = 4103
        private const val REQ_MEDIA_BATCH = 4104
        private const val REQ_ALL_FILES_LEGACY = 4105
        private const val HASH_BUFFER = 256 * 1024

        private const val INTERNAL_STORAGE_ROOT = "/storage/emulated/0"
        private const val MEDIASTORE_IMAGES_URI = "whittle://mediastore/images"
        private const val MEDIASTORE_VIDEOS_URI = "whittle://mediastore/videos"
        private const val MEDIASTORE_AUDIO_URI = "whittle://mediastore/audio"
        private const val THUMBNAIL_THREADS = 4
        private const val EXTERNAL_STORAGE_DOCUMENTS = "com.android.externalstorage.documents"

        /** Files sent to Flutter in one message during a scan. */
        private const val SCAN_PAGE_SIZE = 500

        /** Up to here, files in an added folder are looked up one by one. */
        private const val MAX_SINGLE_LOOKUPS = 50

        /** Enough to tell a video .ts from a script, and a still .webp from an animated one. */
        private const val HEADER_BYTES = 400
    }

    private val channel = MethodChannel(messenger, CHANNEL)
    private val executor = Executors.newCachedThreadPool()
    private val metricsExecutor = Executors.newSingleThreadExecutor()

    // Decoding is memory-heavy (a single 4K video frame is ~33 MB), so a grid
    // of thumbnails must queue instead of decoding all at once.
    private val thumbnailExecutor = Executors.newFixedThreadPool(THUMBNAIL_THREADS)
    private val metricsRequestSeq = AtomicLong(0)
    private val scanSeq = AtomicLong(0)
    private val scans = ConcurrentHashMap<Long, LibraryScan>()
    private val mainHandler = Handler(Looper.getMainLooper())

    private var pendingTreeResult: MethodChannel.Result? = null
    private var pendingPermResult: MethodChannel.Result? = null
    private var pendingAllFilesResult: MethodChannel.Result? = null
    private var pendingTrashResult: MethodChannel.Result? = null
    private var pendingTrashPlainPath: String? = null

    private class PendingBatch(
        val op: String,
        val uris: List<String>,
        val resolvedUris: Map<String, Uri>,
        val preSettled: Map<String, Map<String, Any?>>,
        val result: MethodChannel.Result
    )
    private var pendingBatch: PendingBatch? = null

    init {
        channel.setMethodCallHandler(this)
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        metricsRequestSeq.incrementAndGet()
        metricsExecutor.shutdownNow()
        thumbnailExecutor.shutdownNow()
        executor.shutdownNow()
        scans.clear()
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getAccessStatus" -> runAsync(result) { buildAccessStatus() }
            "sdkInt" -> result.success(Build.VERSION.SDK_INT)
            "mediaBatch" -> {
                val op = call.argument<String>("op") ?: "trash"
                val uris = call.argument<List<String>>("uris") ?: emptyList()
                mediaBatch(op, uris, result)
            }
            "requestMediaPermissions" -> requestMediaPermissions(result)
            "requestAllFilesAccess" -> requestAllFilesAccess(result)
            "pickFolderTree" -> launchFolderPicker(result)
            "releaseFolderTree" -> {
                val uriStr = call.argument<String>("uri") ?: ""
                runAsync(result) {
                    releasePersistedTree(uriStr)
                    true
                }
            }
            "listDirectory" -> {
                val uriStr = call.argument<String>("uri") ?: ""
                val recursive = call.argument<Boolean>("recursive") ?: false
                runAsync(result) { listDirectory(uriStr, recursive) }
            }
            "entriesIn" -> {
                val folder = call.argument<String>("folder") ?: ""
                val files = call.argument<List<Map<String, String?>>>("files").orEmpty()
                runAsync(result) { entriesIn(folder, files) }
            }
            "startScan" -> {
                val id = scanSeq.incrementAndGet()
                scans[id] = LibraryScan()
                result.success(id)
            }
            "nextScanPage" -> {
                val scan = scans[call.argument<Number>("scan")?.toLong()]
                runAsync(result) {
                    checkNotNull(scan) { "The scan has already ended" }.nextPage()
                }
            }
            "endScan" -> {
                val scan = scans.remove(call.argument<Number>("scan")?.toLong())
                runAsync(result) {
                    scan?.close()
                    null
                }
            }
            "readHeaders" -> {
                val uris = call.argument<List<String>>("uris").orEmpty()
                runAsync(result) { uris.map { readByteRange(it, 0L, HEADER_BYTES) } }
            }
            "getThumbnail" -> {
                val uriStr = call.argument<String>("uri") ?: ""
                val isVideo = call.argument<Boolean>("isVideo") ?: false
                val maxW = call.argument<Int>("maxWidth") ?: 360
                val maxH = call.argument<Int>("maxHeight") ?: 360
                runAsync(result, thumbnailExecutor) {
                    loadThumbnail(uriStr, isVideo, maxW, maxH)
                }
            }
            "getFileMetadata" -> {
                val uriStr = call.argument<String>("uri") ?: ""
                val name = call.argument<String>("name") ?: ""
                val mimeType = call.argument<String>("mimeType")
                runAsync(result) { loadFileMetadata(uriStr, name, mimeType) }
            }
            "readBytes" -> {
                val uriStr = call.argument<String>("uri") ?: ""
                val offset = (call.argument<Number>("offset") ?: 0).toLong()
                val length = (call.argument<Number>("length") ?: 32768).toInt()
                runAsync(result) { readByteRange(uriStr, offset, length) }
            }
            "sha256" -> {
                val uriStr = call.argument<String>("uri") ?: ""
                runAsync(result) { sha256Of(uriStr) }
            }
            "sameBytes" -> {
                val a = call.argument<String>("a") ?: ""
                val b = call.argument<String>("b") ?: ""
                runAsync(result) { sameBytes(a, b) }
            }
            "readFullImage" -> {
                val uriStr = call.argument<String>("uri") ?: ""
                runAsync(result) { readFullBytesCapped(uriStr, 20 * 1024 * 1024) }
            }
            "verifyFileIdentity" -> {
                val uriStr = call.argument<String>("uri") ?: ""
                val expectedSize = (call.argument<Number>("sizeBytes") ?: -1).toLong()
                val expectedModified = (call.argument<Number>("modifiedAt") ?: -1).toLong()
                val expectedName = call.argument<String>("expectedName")
                val expectedParentPath = call.argument<String>("expectedParentPath")
                runAsync(result) {
                    verifyFileIdentity(
                        uriStr,
                        expectedSize,
                        expectedModified,
                        expectedName,
                        expectedParentPath
                    )
                }
            }
            "missingFiles" -> {
                val files = call.argument<List<Map<String, Any?>>>("files") ?: emptyList()
                runAsync(result) { missingFiles(files) }
            }
            "checkDestinationAvailable" -> {
                val uriStr = call.argument<String>("uri") ?: ""
                runAsync(result) { isDestinationWritable(uriStr) }
            }
            "createFolder" -> {
                val parentUri = call.argument<String>("parentUri") ?: ""
                val name = call.argument<String>("name") ?: ""
                runAsync(result) { createFolder(parentUri, name) }
            }
            "recreateFolder" -> {
                val uriStr = call.argument<String>("uri") ?: ""
                runAsync(result) { recreateFolder(uriStr) }
            }
            "measureFolderSizes" -> {
                @Suppress("UNCHECKED_CAST")
                val paths = (call.argument<List<Any?>>("paths") ?: emptyList())
                    .mapNotNull { it as? String }
                val seq = metricsRequestSeq.incrementAndGet()
                metricsExecutor.execute {
                    try {
                        val value = measureFolderSizes(paths, seq)
                        mainHandler.post { result.success(value) }
                    } catch (e: Exception) {
                        mainHandler.post {
                            result.error("WHITTLE_IO", e.message ?: "Storage error", null)
                        }
                    }
                }
            }
            "cancelFolderSizes" -> {
                metricsRequestSeq.incrementAndGet()
                result.success(true)
            }
            "renameEntry" -> {
                val uriStr = call.argument<String>("uri") ?: ""
                val newName = call.argument<String>("newName") ?: ""
                runAsync(result) { renameEntry(uriStr, newName) }
            }
            "copyEntry" -> {
                val sourceUri = call.argument<String>("sourceUri") ?: ""
                val destUri = call.argument<String>("destinationUri") ?: ""
                val conflict = call.argument<String>("conflict") ?: "ask"
                runAsync(result) { copyOrMoveEntry(sourceUri, destUri, deleteSource = false, conflict = conflict) }
            }
            "moveEntry" -> {
                val sourceUri = call.argument<String>("sourceUri") ?: ""
                val destUri = call.argument<String>("destinationUri") ?: ""
                val conflict = call.argument<String>("conflict") ?: "ask"
                runAsync(result) { copyOrMoveEntry(sourceUri, destUri, deleteSource = true, conflict = conflict) }
            }
            "trashEntry" -> {
                val uriStr = call.argument<String>("uri") ?: ""
                trashEntry(uriStr, result)
            }
            "deleteEntryPermanently" -> {
                val uriStr = call.argument<String>("uri") ?: ""
                runAsync(result) { deletePermanently(uriStr) }
            }
            "openWith" -> {
                val uriStr = call.argument<String>("uri") ?: ""
                val mimeType = call.argument<String>("mimeType")
                result.success(openWith(uriStr, mimeType))
            }
            else -> result.notImplemented()
        }
    }

    private fun runAsync(
        result: MethodChannel.Result,
        on: ExecutorService = executor,
        block: () -> Any?
    ) {
        on.execute {
            try {
                val value = block()
                mainHandler.post { result.success(value) }
            } catch (e: Exception) {
                mainHandler.post {
                    result.error("WHITTLE_IO", e.message ?: "Storage error", null)
                }
            } catch (_: OutOfMemoryError) {
                // An Error escaping a worker thread would close the whole app.
                mainHandler.post {
                    result.error("WHITTLE_IO", "Not enough memory to read this file", null)
                }
            }
        }
    }

    /**
     * Stat-only recursive folder sizing on a single serialized background
     * worker. Aborts promptly whenever [metricsRequestSeq] advances due to
     * navigation or cancellation so walks never overlap or outlive the folder.
     */
    private fun measureFolderSizes(
        paths: List<String>,
        seq: Long
    ): Map<String, Map<String, Long>> {
        val out = HashMap<String, Map<String, Long>>()
        for (path in paths) {
            if (metricsRequestSeq.get() != seq) return emptyMap()
            if (!path.startsWith("/") || isProtectedPlainPath(path)) continue
            val root = File(path)
            if (!root.exists() || !root.isDirectory) continue
            var totalBytes = 0L
            var itemCount = 0L
            var checked = 0
            val visited = HashSet<String>()
            val stack = ArrayDeque<File>()
            stack.add(root)
            while (stack.isNotEmpty()) {
                if (metricsRequestSeq.get() != seq) return emptyMap()
                val dir = stack.removeLast()
                val canonical = try {
                    dir.canonicalPath
                } catch (_: Exception) {
                    continue
                }
                if (!visited.add(canonical)) continue
                val children = dir.listFiles() ?: continue
                for (child in children) {
                    if ((++checked and 63) == 0 && metricsRequestSeq.get() != seq) {
                        return emptyMap()
                    }
                    val abs = child.absolutePath
                    if (isProtectedPlainPath(abs)) continue
                    if (child.isDirectory) {
                        val isLink = try {
                            child.canonicalPath != child.absolutePath &&
                                !child.canonicalPath.startsWith(canonical)
                        } catch (_: Exception) {
                            true
                        }
                        if (!isLink) stack.add(child)
                    } else if (child.isFile) {
                        itemCount++
                        val len = child.length()
                        if (len > 0L) totalBytes += len
                    }
                }
            }
            out[path] = mapOf(
                "totalBytes" to totalBytes,
                "itemCount" to itemCount
            )
        }
        return out
    }

    private fun requiredMediaPermissions(): Array<String> {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            arrayOf(
                Manifest.permission.READ_MEDIA_IMAGES,
                Manifest.permission.READ_MEDIA_VIDEO,
                Manifest.permission.READ_MEDIA_AUDIO
            )
        } else {
            arrayOf(Manifest.permission.READ_EXTERNAL_STORAGE)
        }
    }

    private fun hasMediaPermission(): Boolean {
        return requiredMediaPermissions().any { perm ->
            ContextCompat.checkSelfPermission(activity, perm) == PackageManager.PERMISSION_GRANTED
        }
    }

    private fun hasAllFilesAccess(): Boolean {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            Environment.isExternalStorageManager()
        } else {
            val readOk = ContextCompat.checkSelfPermission(
                activity,
                Manifest.permission.READ_EXTERNAL_STORAGE
            ) == PackageManager.PERMISSION_GRANTED
            val writeOk = ContextCompat.checkSelfPermission(
                activity,
                Manifest.permission.WRITE_EXTERNAL_STORAGE
            ) == PackageManager.PERMISSION_GRANTED
            readOk && writeOk
        }
    }

    private fun requestAllFilesAccess(result: MethodChannel.Result) {
        if (hasAllFilesAccess()) {
            result.success(true)
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            try {
                val intent = Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION).apply {
                    data = Uri.parse("package:${activity.packageName}")
                }
                activity.startActivity(intent)
            } catch (_: Exception) {
                try {
                    activity.startActivity(Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION))
                } catch (_: Exception) {
                }
            }
            // Flutter re-checks hasAllFilesAccess on lifecycle resume.
            result.success(hasAllFilesAccess())
            return
        }
        pendingAllFilesResult?.success(false)
        pendingAllFilesResult = result
        ActivityCompat.requestPermissions(
            activity,
            arrayOf(
                Manifest.permission.READ_EXTERNAL_STORAGE,
                Manifest.permission.WRITE_EXTERNAL_STORAGE
            ),
            REQ_ALL_FILES_LEGACY
        )
    }

    private fun requestMediaPermissions(result: MethodChannel.Result) {
        if (hasMediaPermission()) {
            result.success(true)
            return
        }
        pendingPermResult?.success(false)
        pendingPermResult = result
        ActivityCompat.requestPermissions(activity, requiredMediaPermissions(), REQ_MEDIA_PERMS)
    }

    fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ): Boolean {
        if (requestCode == REQ_ALL_FILES_LEGACY) {
            val granted = hasAllFilesAccess()
            pendingAllFilesResult?.success(granted)
            pendingAllFilesResult = null
            return true
        }
        if (requestCode != REQ_MEDIA_PERMS) return false
        val granted = grantResults.any { it == PackageManager.PERMISSION_GRANTED }
        pendingPermResult?.success(granted)
        pendingPermResult = null
        return true
    }

    private fun launchFolderPicker(result: MethodChannel.Result) {
        pendingTreeResult?.success(null)
        pendingTreeResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).apply {
            addFlags(
                Intent.FLAG_GRANT_READ_URI_PERMISSION or
                    Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION or
                    Intent.FLAG_GRANT_PREFIX_URI_PERMISSION
            )
        }
        activity.startActivityForResult(intent, REQ_PICK_TREE)
    }

    fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?): Boolean {
        when (requestCode) {
            REQ_PICK_TREE -> {
                val res = pendingTreeResult
                pendingTreeResult = null
                val uri = if (resultCode == Activity.RESULT_OK) data?.data else null
                if (uri == null) {
                    res?.success(null)
                    return true
                }
                val flags = (data?.flags ?: 0) and
                    (Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
                try {
                    activity.contentResolver.takePersistableUriPermission(
                        uri,
                        if (flags == 0) {
                            Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
                        } else {
                            flags
                        }
                    )
                } catch (_: SecurityException) {
                }
                val doc = DocumentFile.fromTreeUri(activity, uri)
                val label = doc?.name ?: readableSafPath(uri)
                res?.success(
                    mapOf(
                        "id" to uri.toString(),
                        "label" to label,
                        "uri" to uri.toString(),
                        "displayPath" to readableSafPath(uri),
                        "sourceType" to "saf",
                        "isConnected" to (doc?.exists() == true),
                        "isWritable" to (doc?.canWrite() == true)
                    )
                )
                return true
            }
            REQ_MEDIA_BATCH -> {
                val batch = pendingBatch
                pendingBatch = null
                if (batch != null) {
                    val consent = resultCode == Activity.RESULT_OK
                    runAsync(batch.result) {
                        val outcomes = mutableMapOf<String, Map<String, Any?>>()
                        outcomes.putAll(batch.preSettled)
                        for (orig in batch.uris) {
                            if (outcomes.containsKey(orig)) continue
                            val resolved = batch.resolvedUris[orig]
                            val settled = if (resolved != null) {
                                settleBatchItem(batch.op, resolved)
                            } else {
                                mapOf("outcome" to "failed", "message" to "Item could not be resolved.")
                            }
                            if (settled["outcome"] == "succeeded" && isPlainPath(orig)) {
                                rescanPaths(toPlainFile(orig).absolutePath)
                            }
                            outcomes[orig] = settled
                        }
                        mapOf(
                            "consent" to consent,
                            "outcomes" to outcomes
                        )
                    }
                }
                return true
            }
            REQ_TRASH_MEDIA -> {
                val res = pendingTrashResult
                val plainPath = pendingTrashPlainPath
                pendingTrashResult = null
                pendingTrashPlainPath = null
                if (resultCode == Activity.RESULT_OK) {
                    if (plainPath != null) rescanPaths(plainPath)
                    res?.success(mapOf("outcome" to "succeeded"))
                } else {
                    res?.success(
                        mapOf(
                            "outcome" to "failed",
                            "message" to "Trash request was cancelled."
                        )
                    )
                }
                return true
            }
        }
        return false
    }

    private fun releasePersistedTree(uriStr: String) {
        val uri = Uri.parse(uriStr)
        try {
            activity.contentResolver.releasePersistableUriPermission(
                uri,
                Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION
            )
        } catch (_: Exception) {
        }
    }

    private fun buildAccessStatus(): Map<String, Any> {
        val mediaGranted = hasMediaPermission()
        val allFilesGranted = hasAllFilesAccess()
        val locations = mutableListOf<Map<String, Any?>>()
        if (allFilesGranted) {
            val root = File(INTERNAL_STORAGE_ROOT)
            locations.add(
                mapOf(
                    "id" to INTERNAL_STORAGE_ROOT,
                    "label" to "Internal Storage",
                    "uri" to INTERNAL_STORAGE_ROOT,
                    "displayPath" to "Internal Storage",
                    "sourceType" to "directFile",
                    "isConnected" to root.exists(),
                    "isWritable" to root.canWrite()
                )
            )
        }
        if (mediaGranted) {
            locations.add(
                mapOf(
                    "id" to MEDIASTORE_IMAGES_URI,
                    "label" to "Photos & Images",
                    "uri" to MEDIASTORE_IMAGES_URI,
                    "displayPath" to "Shared Media / Images",
                    "sourceType" to "mediaStore",
                    "isConnected" to true,
                    "isWritable" to false
                )
            )
            locations.add(
                mapOf(
                    "id" to MEDIASTORE_VIDEOS_URI,
                    "label" to "Videos",
                    "uri" to MEDIASTORE_VIDEOS_URI,
                    "displayPath" to "Shared Media / Videos",
                    "sourceType" to "mediaStore",
                    "isConnected" to true,
                    "isWritable" to false
                )
            )
            locations.add(
                mapOf(
                    "id" to MEDIASTORE_AUDIO_URI,
                    "label" to "Audio & Music",
                    "uri" to MEDIASTORE_AUDIO_URI,
                    "displayPath" to "Shared Media / Audio",
                    "sourceType" to "mediaStore",
                    "isConnected" to true,
                    "isWritable" to false
                )
            )
        }
        for (perm in activity.contentResolver.persistedUriPermissions) {
            val uri = perm.uri
            val doc = DocumentFile.fromTreeUri(activity, uri)
            val exists = doc?.exists() == true
            locations.add(
                mapOf(
                    "id" to uri.toString(),
                    "label" to (doc?.name ?: readableSafPath(uri)),
                    "uri" to uri.toString(),
                    "displayPath" to readableSafPath(uri),
                    "sourceType" to "saf",
                    "isConnected" to exists,
                    "isWritable" to (perm.isWritePermission && exists)
                )
            )
        }
        return mapOf(
            "hasMediaAccess" to mediaGranted,
            "hasAllFilesAccess" to allFilesGranted,
            "locations" to locations
        )
    }

    /**
     * One key per physical file, whichever way it was listed: MediaStore
     * and a folder grant must agree, or a file shows up as its own copy.
     * Shape: `<volume>/<path>:<size>`, lowercase, volume "primary" for
     * internal storage and the card's id otherwise.
     */
    private fun canonicalKey(volume: String?, path: String, size: Long): String {
        val vol = when (volume?.lowercase()) {
            null, "", "external", "external_primary" -> "primary"
            else -> volume.lowercase()
        }
        return "$vol/${path.trim('/')}:$size".lowercase()
    }

    private fun safCanonicalKey(displayPath: String, size: Long): String {
        return if (displayPath.startsWith("Internal Storage/")) {
            canonicalKey("primary", displayPath.removePrefix("Internal Storage/"), size)
        } else {
            // "1234-5678/DCIM/x.jpg": the first segment is the volume.
            val vol = displayPath.substringBefore('/')
            canonicalKey(vol, displayPath.substringAfter('/'), size)
        }
    }

    private fun readableSafPath(uri: Uri): String {
        return try {
            readableDocPath(DocumentsContract.getTreeDocumentId(uri))
        } catch (_: Exception) {
            uri.lastPathSegment ?: uri.toString()
        }
    }

    private fun readableDocPath(docId: String): String =
        docId.replace("primary:", "Internal Storage/").replace(":", "/")

    private fun isPlainPath(uriStr: String): Boolean =
        uriStr.startsWith("/") || uriStr.startsWith("file://")

    private fun toPlainFile(uriStr: String): File =
        if (uriStr.startsWith("file://")) {
            File(Uri.parse(uriStr).path ?: uriStr.removePrefix("file://"))
        } else {
            File(uriStr)
        }

    private fun openAnyInputStream(uriStr: String): java.io.InputStream? {
        return if (isPlainPath(uriStr)) {
            val f = toPlainFile(uriStr)
            if (f.exists() && f.isFile && f.canRead()) FileInputStream(f) else null
        } else {
            activity.contentResolver.openInputStream(Uri.parse(uriStr))
        }
    }

    private fun rescanPaths(vararg paths: String) {
        val clean = paths.filter { it.isNotBlank() }.toTypedArray()
        if (clean.isEmpty()) return
        try {
            MediaScannerConnection.scanFile(activity.applicationContext, clean, null, null)
        } catch (_: Exception) {
        }
    }

    @Suppress("DEPRECATION")
    private fun resolveMediaStoreUriForPlainPath(file: File): Uri? {
        val absPath = file.absolutePath
        val collections = listOf(
            MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
            MediaStore.Video.Media.EXTERNAL_CONTENT_URI,
            MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
        )
        for (collection in collections) {
            try {
                activity.contentResolver.query(
                    collection,
                    arrayOf(MediaStore.MediaColumns._ID),
                    "${MediaStore.MediaColumns.DATA} = ?",
                    arrayOf(absPath),
                    null
                )?.use { c ->
                    if (c.moveToFirst()) {
                        val id = c.getLong(0)
                        return ContentUris.withAppendedId(collection, id)
                    }
                }
            } catch (_: Exception) {
            }
        }
        return null
    }

    private fun readablePlainPath(file: File): String {
        val abs = file.absolutePath.trimEnd('/')
        return when {
            abs == INTERNAL_STORAGE_ROOT -> "Internal Storage"
            abs.startsWith("$INTERNAL_STORAGE_ROOT/") ->
                "Internal Storage/" + abs.removePrefix("$INTERNAL_STORAGE_ROOT/")
            else -> abs
        }
    }

    private fun plainCanonicalKey(file: File, size: Long): String {
        val abs = file.absolutePath.trimEnd('/')
        return if (abs.startsWith("$INTERNAL_STORAGE_ROOT/")) {
            canonicalKey("primary", abs.removePrefix("$INTERNAL_STORAGE_ROOT/"), size)
        } else {
            canonicalKey("primary", abs.trimStart('/'), size)
        }
    }

    private fun isProtectedPlainPath(absPath: String): Boolean {
        val normalized = absPath.replace('\\', '/').trimEnd('/').lowercase()
        if (normalized == "/system" || normalized.startsWith("/system/") ||
            normalized == "/proc" || normalized.startsWith("/proc/") ||
            normalized == "/sys" || normalized.startsWith("/sys/") ||
            normalized == "/vendor" || normalized.startsWith("/vendor/") ||
            normalized == "/data" || normalized.startsWith("/data/")
        ) {
            return true
        }
        val rootPrefix = INTERNAL_STORAGE_ROOT.trimEnd('/').lowercase()
        val relUnderRoot: String? = when {
            normalized.startsWith("$rootPrefix/") -> normalized.removePrefix("$rootPrefix/")
            normalized.startsWith("/storage/") -> {
                val afterStorage = normalized.removePrefix("/storage/")
                val slash = afterStorage.indexOf('/')
                if (slash > 0) afterStorage.substring(slash + 1) else null
            }
            else -> null
        }
        if (relUnderRoot != null) {
            if (relUnderRoot == "android/data" || relUnderRoot.startsWith("android/data/") ||
                relUnderRoot == "android/obb" || relUnderRoot.startsWith("android/obb/")
            ) {
                return true
            }
        }
        return false
    }

    /**
     * Allows plain-path destinations only inside user-visible shared storage
     * (primary shared storage or mounted removable volumes under /storage/<vol>),
     * rejecting app-private storage (/data/..., filesDir, Android/data, etc.).
     */
    private fun isAllowedSharedStoragePlainPath(file: File): Boolean {
        val path = try {
            file.canonicalPath
        } catch (_: Exception) {
            file.absolutePath
        }.replace('\\', '/').trimEnd('/')
        val lower = path.lowercase()
        if (isProtectedPlainPath(path)) return false

        val privateDirs = listOfNotNull(
            activity.filesDir,
            activity.cacheDir,
            activity.getExternalFilesDir(null),
            activity.externalCacheDir,
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) activity.dataDir else null
        )
        for (priv in privateDirs) {
            val privPath = try {
                priv.canonicalPath
            } catch (_: Exception) {
                priv.absolutePath
            }.replace('\\', '/').trimEnd('/').lowercase()
            if (lower == privPath || lower.startsWith("$privPath/")) return false
        }

        val allowedRoots = mutableSetOf(INTERNAL_STORAGE_ROOT.trimEnd('/').lowercase())
        try {
            @Suppress("DEPRECATION")
            val envRoot = Environment.getExternalStorageDirectory().canonicalPath
                .replace('\\', '/').trimEnd('/').lowercase()
            if (envRoot.isNotEmpty()) allowedRoots.add(envRoot)
        } catch (_: Exception) {
        }
        for (root in allowedRoots) {
            if (lower == root || lower.startsWith("$root/")) return true
        }

        if (lower.startsWith("/storage/")) {
            val rest = lower.removePrefix("/storage/")
            val volume = rest.substringBefore('/')
            if (volume.isNotEmpty() && volume != "emulated" && volume != "self") {
                return true
            }
        }
        return false
    }

    private fun listPlainDirectory(dir: File, recursive: Boolean): List<Map<String, Any?>> {
        if (!dir.exists() || !dir.isDirectory) return emptyList()
        if (recursive) {
            return walkPlain(dir).map { withHeader(it) }.toList()
        }
        val currentPath = readablePlainPath(dir)
        val parentName = currentPath.substringAfterLast('/').ifEmpty { "Internal Storage" }
        return plainChildren(dir).mapNotNull { child ->
            if (child.isDirectory) {
                val count = try {
                    child.listFiles()?.count { !it.name.startsWith(".whittle-") } ?: 0
                } catch (_: Exception) {
                    0
                }
                plainFolderEntry(child, currentPath, parentName) + ("childCount" to count)
            } else if (child.isFile) {
                withHeader(plainFileEntry(child, currentPath, parentName))
            } else {
                null
            }
        }
    }

    private fun plainFolderEntry(
        folder: File,
        parentPath: String,
        parentName: String
    ): Map<String, Any?> {
        val abs = folder.absolutePath
        return mapOf(
            "id" to abs,
            "uri" to abs,
            "physicalKey" to abs.lowercase(),
            "name" to folder.name,
            "parentPath" to parentPath,
            "parentName" to parentName,
            "sizeBytes" to 0L,
            "modifiedAt" to folder.lastModified(),
            "durationMs" to null,
            "mimeType" to null,
            "isDirectory" to true,
            "isAccessible" to folder.canRead(),
            "sourceType" to "directFile",
            "localPath" to abs
        )
    }

    private fun plainChildren(dir: File): List<File> {
        val children = try {
            dir.listFiles() ?: emptyArray()
        } catch (_: Exception) {
            emptyArray()
        }
        return children.filter {
            !it.name.startsWith(".whittle-") && !isProtectedPlainPath(it.absolutePath)
        }
    }

    /** Every file below [root], found as the caller asks for it. Skips hidden folders. */
    private fun walkPlain(root: File): Sequence<Map<String, Any?>> = sequence {
        val folders = ArrayDeque(listOf(root to 0))
        while (folders.isNotEmpty()) {
            val (dir, depth) = folders.removeLast()
            val currentPath = readablePlainPath(dir)
            val parentName = currentPath.substringAfterLast('/').ifEmpty { "Internal Storage" }
            for (child in plainChildren(dir)) {
                if (child.isDirectory) {
                    if (depth < 14 && !child.name.startsWith(".")) {
                        folders.addLast(child to depth + 1)
                    }
                } else if (child.isFile) {
                    yield(plainFileEntry(child, currentPath, parentName))
                }
            }
        }
    }

    private fun plainFileEntry(
        file: File,
        parentPath: String,
        parentName: String
    ): Map<String, Any?> {
        val abs = file.absolutePath
        val size = file.length()
        val ext = file.name.substringAfterLast('.', "").lowercase()
        val mime = if (ext.isNotEmpty()) {
            MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext)
        } else null
        return mapOf(
            "id" to abs,
            "uri" to abs,
            "physicalKey" to plainCanonicalKey(file, size),
            "name" to file.name,
            "parentPath" to parentPath,
            "parentName" to parentName,
            "sizeBytes" to size,
            "modifiedAt" to file.lastModified(),
            "durationMs" to null,
            "mimeType" to mime,
            "isDirectory" to false,
            "isAccessible" to file.canRead(),
            "sourceType" to "directFile",
            "localPath" to abs,
            "extraMeta" to null
        )
    }

    /**
     * Adds the first bytes of a file that can't be told apart by its name.
     * A scan leaves this to the app, which knows which files are unchanged.
     */
    private fun withHeader(entry: Map<String, Any?>): Map<String, Any?> {
        if (entry["isDirectory"] == true) return entry
        val lower = (entry["name"] as String).lowercase()
        if (!lower.endsWith(".ts") && !lower.endsWith(".webp")) return entry
        return entry + ("headerBytes" to readByteRange(entry["uri"] as String, 0L, HEADER_BYTES))
    }

    private fun maybeReadPlainDuration(name: String, mime: String?, file: File): Long? {
        val lower = name.lowercase()
        val isMedia = mime?.startsWith("video/") == true ||
            mime?.startsWith("audio/") == true ||
            lower.endsWith(".mp4") || lower.endsWith(".mkv") || lower.endsWith(".webm") ||
            lower.endsWith(".mov") || lower.endsWith(".3gp") || lower.endsWith(".m4v") ||
            lower.endsWith(".mp3") || lower.endsWith(".m4a") || lower.endsWith(".wav") ||
            lower.endsWith(".ogg") || lower.endsWith(".flac") || lower.endsWith(".aac") ||
            lower.endsWith(".opus")
        if (!isMedia) return null
        val retriever = MediaMetadataRetriever()
        return try {
            retriever.setDataSource(file.absolutePath)
            retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()
        } catch (_: Exception) {
            null
        } finally {
            try {
                retriever.release()
            } catch (_: Exception) {
            }
        }
    }

    private fun listDirectory(uriStr: String, recursive: Boolean): List<Map<String, Any?>> {
        return when {
            uriStr == MEDIASTORE_IMAGES_URI -> listMediaStore(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, "Images")
            uriStr == MEDIASTORE_VIDEOS_URI -> listMediaStore(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, "Videos")
            uriStr == MEDIASTORE_AUDIO_URI -> listMediaStore(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, "Audio")
            isPlainPath(uriStr) -> listPlainDirectory(toPlainFile(uriStr), recursive)
            else -> listSafDirectory(Uri.parse(uriStr), recursive)
        }
    }

    /**
     * Only these [files] of a folder, each with the "uri" or "name" it has
     * there. Listing the folder for that would also count what is in every
     * subfolder, which takes long in a folder like DCIM.
     */
    private fun entriesIn(
        folder: String,
        files: List<Map<String, String?>>
    ): List<Map<String, Any?>> {
        if (isPlainPath(folder)) {
            val dir = toPlainFile(folder)
            val path = readablePlainPath(dir)
            val name = path.substringAfterLast('/').ifEmpty { "Internal Storage" }
            return files.mapNotNull { wanted ->
                val byUri = wanted["uri"]?.takeIf { isPlainPath(it) }?.let { toPlainFile(it) }
                    ?.takeIf { it.parentFile == dir && it.exists() }
                val file = byUri ?: wanted["name"]?.let { File(dir, it) }
                when {
                    file == null -> null
                    file.isDirectory -> plainFolderEntry(file, path, name)
                    file.isFile -> withHeader(plainFileEntry(file, path, name))
                    else -> null
                }
            }
        }
        val tree = Uri.parse(folder)
        val root = safRoot(tree) ?: return emptyList()
        // Asking for a few files is faster than listing a large folder.
        val single = files.takeIf { it.size <= MAX_SINGLE_LOOKUPS }?.mapNotNull { wanted ->
            wanted["uri"]?.let { safChildAt(tree, root.docId, Uri.parse(it)) }
        }
        val found = if (single?.size == files.size) {
            single
        } else {
            val uris = files.mapNotNull { it["uri"] }.toSet()
            val names = files.mapNotNull { it["name"] }.toSet()
            safChildren(tree, root.docId).filter { it.uri.toString() in uris || it.name in names }
        }
        return found.map { child ->
            if (child.isDirectory) safFolderEntry(child, root.path)
            else withHeader(safFileEntry(child, root.path))
        }
    }

    /**
     * Finds every accessible file, one page at a time. Nothing runs between
     * two pages, so a scan that is dropped halfway stops by itself.
     */
    private inner class LibraryScan {
        private val openCursors = mutableListOf<Cursor>()
        private val seenKeys = HashSet<String>()
        private val entries = accessibleFiles(openCursors).filter { entry ->
            val key = (entry["physicalKey"] as? String).orEmpty()
                .ifEmpty { (entry["uri"] as? String).orEmpty() }
                .lowercase()
            key.isEmpty() || seenKeys.add(key)
        }.iterator()

        /** The next files, or null once there are none left. */
        @Synchronized
        fun nextPage(): List<Map<String, Any?>>? {
            val page = ArrayList<Map<String, Any?>>(SCAN_PAGE_SIZE)
            while (page.size < SCAN_PAGE_SIZE && entries.hasNext()) page.add(entries.next())
            return page.ifEmpty { null }
        }

        @Synchronized
        fun close() {
            openCursors.forEach { it.close() }
            openCursors.clear()
        }
    }

    private fun accessibleFiles(openCursors: MutableList<Cursor>): Sequence<Map<String, Any?>> =
        sequence {
            // MediaStore runs first so media files keep their content://media/ URIs
            // (preserving Trash and batched system consent) when All Files Access or
            // SAF folder grants also walk the same physical files.
            if (hasMediaPermission()) {
                yieldAll(queryMediaStore(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, "Images", openCursors))
                yieldAll(queryMediaStore(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, "Videos", openCursors))
                yieldAll(queryMediaStore(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, "Audio", openCursors))
            }
            val allFiles = hasAllFilesAccess()
            if (allFiles) {
                val root = File(INTERNAL_STORAGE_ROOT)
                if (root.exists() && root.isDirectory) yieldAll(walkPlain(root))
            }
            for (perm in activity.contentResolver.persistedUriPermissions) {
                if (allFiles && isInsidePlainWalk(perm.uri)) continue
                yieldAll(walkSaf(perm.uri))
            }
        }

    /** Whether walking internal storage already lists this added folder. */
    private fun isInsidePlainWalk(tree: Uri): Boolean {
        if (tree.authority != EXTERNAL_STORAGE_DOCUMENTS) return false
        val docId = try {
            DocumentsContract.getTreeDocumentId(tree)
        } catch (_: Exception) {
            return false
        }
        if (!docId.startsWith("primary:")) return false
        // The walk skips hidden folders, so one added by hand still needs its own.
        return docId.removePrefix("primary:").split('/').none { it.startsWith(".") }
    }

    private fun listMediaStore(collection: Uri, fallbackFolder: String): List<Map<String, Any?>> {
        val openCursors = mutableListOf<Cursor>()
        return queryMediaStore(collection, fallbackFolder, openCursors)
            .map { withHeader(it) }
            .toList()
    }

    @Suppress("DEPRECATION")
    private fun queryMediaStore(
        collection: Uri,
        fallbackFolder: String,
        openCursors: MutableList<Cursor>
    ): Sequence<Map<String, Any?>> = sequence {
        val exposeLocalPath = hasAllFilesAccess()
        val projection = mutableListOf(
            MediaStore.MediaColumns._ID,
            MediaStore.MediaColumns.DISPLAY_NAME,
            MediaStore.MediaColumns.SIZE,
            MediaStore.MediaColumns.DATE_MODIFIED,
            MediaStore.MediaColumns.MIME_TYPE
        )
        if (exposeLocalPath) {
            projection.add(MediaStore.MediaColumns.DATA)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            projection.add(MediaStore.MediaColumns.RELATIVE_PATH)
            projection.add(MediaStore.MediaColumns.VOLUME_NAME)
        }
        if (collection != MediaStore.Images.Media.EXTERNAL_CONTENT_URI) {
            projection.add(MediaStore.MediaColumns.DURATION)
        }
        // Audio has no such column, and asking for it fails before Android 10.
        if (collection != MediaStore.Audio.Media.EXTERNAL_CONTENT_URI) {
            projection.add(MediaStore.MediaColumns.DATE_TAKEN)
        }
        val sort = "${MediaStore.MediaColumns.DATE_MODIFIED} DESC"
        activity.contentResolver.query(collection, projection.toTypedArray(), null, null, sort)?.use { cursor ->
            openCursors.add(cursor)
            val idIdx = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns._ID)
            val nameIdx = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns.DISPLAY_NAME)
            val sizeIdx = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns.SIZE)
            val modIdx = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns.DATE_MODIFIED)
            val mimeIdx = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns.MIME_TYPE)
            val dataIdx = if (exposeLocalPath) {
                cursor.getColumnIndex(MediaStore.MediaColumns.DATA)
            } else -1
            val relIdx = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                cursor.getColumnIndex(MediaStore.MediaColumns.RELATIVE_PATH)
            } else -1
            val durIdx = cursor.getColumnIndex(MediaStore.MediaColumns.DURATION)
            val takenIdx = cursor.getColumnIndex(MediaStore.MediaColumns.DATE_TAKEN)
            val volIdx = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                cursor.getColumnIndex(MediaStore.MediaColumns.VOLUME_NAME)
            } else -1

            while (cursor.moveToNext()) {
                val id = cursor.getLong(idIdx)
                val name = cursor.getString(nameIdx) ?: "Unnamed"
                val size = cursor.getLong(sizeIdx)
                val modSec = cursor.getLong(modIdx)
                val mime = cursor.getString(mimeIdx)
                val relPath = if (relIdx >= 0) cursor.getString(relIdx) else null
                val duration = if (durIdx >= 0) cursor.getLong(durIdx) else null
                val takenAt = if (takenIdx >= 0) cursor.getLong(takenIdx) else null
                val rawPath = if (dataIdx >= 0) cursor.getString(dataIdx) else null
                val localPath = if (exposeLocalPath && !rawPath.isNullOrBlank()) {
                    val f = File(rawPath)
                    if (f.exists() && f.isFile && f.canRead()) f.absolutePath else null
                } else null
                val itemUri = ContentUris.withAppendedId(collection, id)
                val parentPath = (relPath ?: "Shared Media/$fallbackFolder").trimEnd('/')
                val parentName = parentPath.substringAfterLast('/').ifEmpty { fallbackFolder }
                val volume = if (volIdx >= 0) cursor.getString(volIdx) else null
                val physicalKey = canonicalKey(volume, "$parentPath/$name", size)

                yield(
                    mapOf(
                        "id" to itemUri.toString(),
                        "uri" to itemUri.toString(),
                        "localPath" to localPath,
                        "physicalKey" to physicalKey,
                        "name" to name,
                        "parentPath" to parentPath,
                        "parentName" to parentName,
                        "sizeBytes" to size,
                        "modifiedAt" to (modSec * 1000L),
                        "takenAt" to takenAt,
                        "durationMs" to duration,
                        "mimeType" to mime,
                        "isDirectory" to false,
                        "isAccessible" to true,
                        "sourceType" to "mediaStore"
                    )
                )
            }
            openCursors.remove(cursor)
        }
    }

    private fun listSafDirectory(uri: Uri, recursive: Boolean): List<Map<String, Any?>> {
        if (recursive) return walkSaf(uri).map { withHeader(it) }.toList()
        val root = safRoot(uri) ?: return emptyList()
        return safChildren(uri, root.docId).map { child ->
            if (child.isDirectory) {
                safFolderEntry(child, root.path) +
                    ("childCount" to safChildren(uri, child.docId).size)
            } else {
                withHeader(safFileEntry(child, root.path))
            }
        }
    }

    private fun safFolderEntry(child: SafChild, parentPath: String): Map<String, Any?> = mapOf(
        "id" to child.uri.toString(),
        "uri" to child.uri.toString(),
        "physicalKey" to "$parentPath/${child.name}".lowercase(),
        "name" to child.name,
        "parentPath" to parentPath,
        "parentName" to parentPath.substringAfterLast('/').ifEmpty { "Folder" },
        "sizeBytes" to 0L,
        "modifiedAt" to child.modifiedAt,
        "durationMs" to null,
        "mimeType" to null,
        "isDirectory" to true,
        "isAccessible" to true,
        "sourceType" to "saf"
    )

    private class SafFolder(val docId: String, val path: String, val depth: Int)

    private class SafChild(
        val uri: Uri,
        val docId: String,
        val name: String,
        val mimeType: String?,
        val size: Long,
        val modifiedAt: Long
    ) {
        val isDirectory get() = mimeType == DocumentsContract.Document.MIME_TYPE_DIR
    }

    /** The folder [uri] points at: an added folder, or one inside it. */
    private fun safRoot(uri: Uri): SafFolder? {
        val root = DocumentFile.fromTreeUri(activity, uri) ?: return null
        if (!root.exists()) return null
        val docId = DocumentsContract.getDocumentId(root.uri)
        return SafFolder(docId, readableDocPath(docId).trimEnd('/'), 0)
    }

    private fun walkSaf(tree: Uri): Sequence<Map<String, Any?>> = sequence {
        val folders = ArrayDeque(listOfNotNull(safRoot(tree)))
        while (folders.isNotEmpty()) {
            val folder = folders.removeLast()
            for (child in safChildren(tree, folder.docId)) {
                if (!child.isDirectory) {
                    yield(safFileEntry(child, folder.path))
                } else if (folder.depth < 12) {
                    folders.addLast(
                        SafFolder(child.docId, "${folder.path}/${child.name}", folder.depth + 1)
                    )
                }
            }
        }
    }

    /** Everything in one folder with a single query, instead of several for each file. */
    private fun safChildren(tree: Uri, docId: String): List<SafChild> =
        querySaf(tree, DocumentsContract.buildChildDocumentsUriUsingTree(tree, docId))

    /**
     * One file directly in the folder [docId]. Null when it is not there, or
     * when the kind of storage does not say where a file is.
     */
    private fun safChildAt(tree: Uri, docId: String, file: Uri): SafChild? {
        if (file.authority != EXTERNAL_STORAGE_DOCUMENTS || file.authority != tree.authority) {
            return null
        }
        val id = try {
            DocumentsContract.getDocumentId(file)
        } catch (_: Exception) {
            return null
        }
        val inside = if (docId.endsWith(":")) docId else "$docId/"
        if (!id.startsWith(inside) || id.removePrefix(inside).contains('/')) return null
        return querySaf(tree, DocumentsContract.buildDocumentUriUsingTree(tree, id)).firstOrNull()
    }

    private fun querySaf(tree: Uri, uri: Uri): List<SafChild> {
        val columns = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
            DocumentsContract.Document.COLUMN_SIZE,
            DocumentsContract.Document.COLUMN_LAST_MODIFIED
        )
        val children = mutableListOf<SafChild>()
        try {
            activity.contentResolver.query(uri, columns, null, null, null)?.use { cursor ->
                while (cursor.moveToNext()) {
                    val childId = cursor.getString(0) ?: continue
                    children.add(
                        SafChild(
                            uri = DocumentsContract.buildDocumentUriUsingTree(tree, childId),
                            docId = childId,
                            name = cursor.getString(1) ?: continue,
                            mimeType = cursor.getString(2),
                            size = cursor.getLong(3),
                            modifiedAt = cursor.getLong(4)
                        )
                    )
                }
            }
        } catch (_: Exception) {
            // A folder that can't be read is listed as empty.
        }
        return children
    }

    private fun safFileEntry(child: SafChild, parentPath: String): Map<String, Any?> = mapOf(
        "id" to child.uri.toString(),
        "uri" to child.uri.toString(),
        "physicalKey" to safCanonicalKey("$parentPath/${child.name}", child.size),
        "name" to child.name,
        "parentPath" to parentPath,
        "parentName" to parentPath.substringAfterLast('/').ifEmpty { "Folder" },
        "sizeBytes" to child.size,
        "modifiedAt" to child.modifiedAt,
        "durationMs" to null,
        "mimeType" to child.mimeType,
        "isDirectory" to false,
        "isAccessible" to !child.mimeType.isNullOrEmpty(),
        "sourceType" to "saf",
        "extraMeta" to null
    )

    private fun loadFileMetadata(
        uriStr: String,
        name: String,
        mimeType: String?
    ): Map<String, Any?> {
        if (isPlainPath(uriStr)) {
            val file = toPlainFile(uriStr)
            if (!file.exists() || !file.isFile) {
                return mapOf("durationMs" to null, "extraMeta" to null)
            }
            val fileName = name.ifBlank { file.name }
            val ext = fileName.substringAfterLast('.', "").lowercase()
            val mime = mimeType ?: if (ext.isNotEmpty()) {
                MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext)
            } else null
            val duration = queryMediaStoreDurationForPlainPath(file)
                ?: maybeReadPlainDuration(fileName, mime, file)
            val extraMeta = if (fileName.lowercase().endsWith(".apk")) {
                readApkMetaFromFile(file)
            } else null
            return mapOf("durationMs" to duration, "extraMeta" to extraMeta)
        }
        val uri = Uri.parse(uriStr)
        val duration = if (uriStr.startsWith("content://media/")) {
            queryMediaStoreDuration(uri)
        } else {
            maybeReadSafDuration(name, mimeType, uri)
        }
        val extraMeta = maybeReadApkMeta(name, uri)
        return mapOf("durationMs" to duration, "extraMeta" to extraMeta)
    }

    @Suppress("DEPRECATION")
    private fun queryMediaStoreDurationForPlainPath(file: File): Long? {
        val absPath = file.absolutePath
        val collections = listOf(
            MediaStore.Video.Media.EXTERNAL_CONTENT_URI,
            MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
        )
        for (collection in collections) {
            try {
                activity.contentResolver.query(
                    collection,
                    arrayOf(MediaStore.MediaColumns.DURATION),
                    "${MediaStore.MediaColumns.DATA} = ?",
                    arrayOf(absPath),
                    null
                )?.use { c ->
                    if (c.moveToFirst() && !c.isNull(0)) {
                        val ms = c.getLong(0)
                        if (ms > 0L) return ms
                    }
                }
            } catch (_: Exception) {
            }
        }
        return null
    }

    private fun queryMediaStoreDuration(uri: Uri): Long? {
        return try {
            activity.contentResolver.query(
                uri,
                arrayOf(MediaStore.MediaColumns.DURATION),
                null,
                null,
                null
            )?.use { c ->
                if (c.moveToFirst() && !c.isNull(0)) {
                    val ms = c.getLong(0)
                    if (ms > 0L) ms else null
                } else null
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun maybeReadSafDuration(name: String, mime: String?, uri: Uri): Long? {
        val lower = name.lowercase()
        val isMedia = mime?.startsWith("video/") == true ||
            mime?.startsWith("audio/") == true ||
            lower.endsWith(".mp4") || lower.endsWith(".mkv") || lower.endsWith(".webm") ||
            lower.endsWith(".mov") || lower.endsWith(".3gp") || lower.endsWith(".m4v") ||
            lower.endsWith(".mp3") || lower.endsWith(".m4a") || lower.endsWith(".wav") ||
            lower.endsWith(".ogg") || lower.endsWith(".flac") || lower.endsWith(".aac") ||
            lower.endsWith(".opus")
        if (!isMedia) return null
        val retriever = MediaMetadataRetriever()
        return try {
            retriever.setDataSource(activity, uri)
            retriever.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toLongOrNull()
        } catch (_: Exception) {
            null
        } finally {
            try {
                retriever.release()
            } catch (_: Exception) {
            }
        }
    }

    private fun maybeReadApkMeta(name: String, uri: Uri): Map<String, String>? {
        if (!name.lowercase().endsWith(".apk")) return null
        val tmp = File(activity.cacheDir, "whittle_apk_${System.nanoTime()}.apk")
        return try {
            activity.contentResolver.openInputStream(uri)?.use { input ->
                tmp.outputStream().use { out ->
                    val buf = ByteArray(65536)
                    var copied = 0L
                    val maxApkInspectBytes = 200L * 1024L * 1024L
                    while (true) {
                        val n = input.read(buf)
                        if (n <= 0) break
                        copied += n
                        if (copied > maxApkInspectBytes) return null
                        out.write(buf, 0, n)
                    }
                }
            } ?: return null
            readApkMetaFromFile(tmp)
        } catch (_: Exception) {
            null
        } finally {
            try {
                if (tmp.exists()) tmp.delete()
            } catch (_: Exception) {
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun readApkMetaFromFile(file: File): Map<String, String>? {
        return try {
            val pm = activity.packageManager
            val info = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                pm.getPackageArchiveInfo(
                    file.absolutePath,
                    PackageManager.PackageInfoFlags.of(0)
                )
            } else {
                pm.getPackageArchiveInfo(file.absolutePath, 0)
            } ?: return null
            val meta = mutableMapOf<String, String>()
            info.packageName?.takeIf { it.isNotBlank() }?.let {
                meta["packageName"] = it
            }
            info.versionName?.takeIf { it.isNotBlank() }?.let {
                meta["versionName"] = it
            }
            info.applicationInfo?.let { appInfo ->
                appInfo.sourceDir = file.absolutePath
                appInfo.publicSourceDir = file.absolutePath
                val label = pm.getApplicationLabel(appInfo)?.toString()
                if (!label.isNullOrBlank()) {
                    meta["appLabel"] = label
                }
            }
            if (meta.isEmpty()) null else meta
        } catch (_: Exception) {
            null
        }
    }

    private fun loadThumbnail(uriStr: String, isVideo: Boolean, maxW: Int, maxH: Int): ByteArray? {
        return try {
            if (isPlainPath(uriStr)) {
                val file = toPlainFile(uriStr)
                if (!file.exists() || !file.isFile) return null
                if (isVideo) {
                    val retriever = MediaMetadataRetriever()
                    try {
                        retriever.setDataSource(file.absolutePath)
                        val frame = videoFrame(retriever, maxW, maxH)
                        if (frame != null) {
                            return compressBitmap(scaleBitmap(frame, maxW, maxH))
                        }
                    } finally {
                        retriever.release()
                    }
                    return null
                }
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                    val decoded = Api28ImageDecoder.decodeFile(file, maxW, maxH)
                    if (decoded != null) return compressBitmap(decoded)
                }
                val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
                BitmapFactory.decodeFile(file.absolutePath, bounds)
                if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
                var sample = 1
                while (bounds.outWidth / sample > maxW * 2 || bounds.outHeight / sample > maxH * 2) {
                    sample *= 2
                }
                val opts = BitmapFactory.Options().apply { inSampleSize = sample }
                val bmp = BitmapFactory.decodeFile(file.absolutePath, opts) ?: return null
                return compressBitmap(scaleBitmap(bmp, maxW, maxH))
            }
            val uri = Uri.parse(uriStr)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q &&
                uriStr.startsWith("content://media/") &&
                (isVideo || (maxW <= 512 && maxH <= 512))
            ) {
                val bmp = activity.contentResolver.loadThumbnail(uri, Size(maxW, maxH), null)
                return compressBitmap(bmp)
            }
            if (isVideo) {
                val retriever = MediaMetadataRetriever()
                try {
                    retriever.setDataSource(activity, uri)
                    val frame = videoFrame(retriever, maxW, maxH)
                    if (frame != null) {
                        val scaled = scaleBitmap(frame, maxW, maxH)
                        return compressBitmap(scaled)
                    }
                } finally {
                    retriever.release()
                }
                return null
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                val decoded = Api28ImageDecoder.decodeUri(activity.contentResolver, uri, maxW, maxH)
                if (decoded != null) return compressBitmap(decoded)
            }
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            activity.contentResolver.openInputStream(uri)?.use {
                BitmapFactory.decodeStream(it, null, bounds)
            }
            if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
            var sample = 1
            while (bounds.outWidth / sample > maxW * 2 || bounds.outHeight / sample > maxH * 2) {
                sample *= 2
            }
            val opts = BitmapFactory.Options().apply { inSampleSize = sample }
            val bmp = activity.contentResolver.openInputStream(uri)?.use {
                BitmapFactory.decodeStream(it, null, opts)
            } ?: return null
            compressBitmap(scaleBitmap(bmp, maxW, maxH))
        } catch (_: Exception) {
            null
        } catch (_: OutOfMemoryError) {
            null
        }
    }

    /** First frame, scaled while decoding where Android supports it. */
    private fun videoFrame(retriever: MediaMetadataRetriever, maxW: Int, maxH: Int): Bitmap? =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            retriever.getScaledFrameAtTime(
                0,
                MediaMetadataRetriever.OPTION_CLOSEST_SYNC,
                maxW,
                maxH
            )
        } else {
            retriever.getFrameAtTime(0)
        }

    @RequiresApi(Build.VERSION_CODES.P)
    private object Api28ImageDecoder {
        fun decodeFile(file: File, maxW: Int, maxH: Int): Bitmap? =
            decodeSource(ImageDecoder.createSource(file), maxW, maxH)

        fun decodeUri(
            resolver: android.content.ContentResolver,
            uri: Uri,
            maxW: Int,
            maxH: Int
        ): Bitmap? = decodeSource(ImageDecoder.createSource(resolver, uri), maxW, maxH)

        private fun decodeSource(
            source: ImageDecoder.Source,
            maxW: Int,
            maxH: Int
        ): Bitmap? {
            return try {
                ImageDecoder.decodeBitmap(source) { decoder, info, _ ->
                    // Software allocator is required for Bitmap.compress() and preserves
                    // EXIF orientation and HEIC/alpha channels natively.
                    decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
                    val srcW = info.size.width
                    val srcH = info.size.height
                    if (srcW > 0 && srcH > 0) {
                        val ratio = minOf(
                            maxW.toFloat() / srcW,
                            maxH.toFloat() / srcH,
                            1f
                        )
                        if (ratio < 1f) {
                            decoder.setTargetSize(
                                maxOf(1, (srcW * ratio).toInt()),
                                maxOf(1, (srcH * ratio).toInt())
                            )
                        }
                    }
                }
            } catch (_: Exception) {
                null
            }
        }
    }

    private fun scaleBitmap(src: Bitmap, maxW: Int, maxH: Int): Bitmap {
        val ratio = minOf(maxW.toFloat() / src.width, maxH.toFloat() / src.height, 1f)
        if (ratio >= 1f) return src
        return Bitmap.createScaledBitmap(
            src,
            maxOf(1, (src.width * ratio).toInt()),
            maxOf(1, (src.height * ratio).toInt()),
            true
        )
    }

    private fun compressBitmap(bmp: Bitmap): ByteArray {
        val out = ByteArrayOutputStream()
        if (bmp.hasAlpha()) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                bmp.compress(Bitmap.CompressFormat.WEBP_LOSSY, 85, out)
            } else {
                bmp.compress(Bitmap.CompressFormat.PNG, 100, out)
            }
        } else {
            bmp.compress(Bitmap.CompressFormat.JPEG, 82, out)
        }
        return out.toByteArray()
    }

    /** SHA-256 of a whole file in 256 KB reads; null when it can't be read. */
    private fun sha256Of(uriStr: String): String? {
        return try {
            val digest = MessageDigest.getInstance("SHA-256")
            openAnyInputStream(uriStr)?.use { input ->
                val buffer = ByteArray(HASH_BUFFER)
                while (true) {
                    val read = input.read(buffer)
                    if (read < 0) break
                    if (read > 0) digest.update(buffer, 0, read)
                }
            } ?: return null
            digest.digest().joinToString("") { "%02x".format(it) }
        } catch (_: Exception) {
            null
        }
    }

    /** True only when both files read fully and every byte matches. */
    private fun sameBytes(a: String, b: String): Boolean {
        return try {
            val inA = openAnyInputStream(a) ?: return false
            inA.use {
                val inB = openAnyInputStream(b) ?: return false
                inB.use { streamsEqual(inA, inB) }
            }
        } catch (_: Exception) {
            false
        }
    }

    private fun streamsEqual(inA: java.io.InputStream, inB: java.io.InputStream): Boolean {
        val bufA = ByteArray(HASH_BUFFER)
        val bufB = ByteArray(HASH_BUFFER)
        while (true) {
            val readA = readFully(inA, bufA)
            val readB = readFully(inB, bufB)
            if (readA != readB) return false
            if (readA == 0) return true
            for (i in 0 until readA) {
                if (bufA[i] != bufB[i]) return false
            }
        }
    }

    private fun readFully(input: java.io.InputStream, buffer: ByteArray): Int {
        var total = 0
        while (total < buffer.size) {
            val read = input.read(buffer, total, buffer.size - total)
            if (read < 0) break
            total += read
        }
        return total
    }

    private fun readByteRange(uriStr: String, offset: Long, length: Int): ByteArray? {
        return try {
            openAnyInputStream(uriStr)?.use { input ->
                var skipped = 0L
                while (skipped < offset) {
                    val s = input.skip(offset - skipped)
                    if (s <= 0) break
                    skipped += s
                }
                val buffer = ByteArray(length)
                var totalRead = 0
                while (totalRead < length) {
                    val read = input.read(buffer, totalRead, length - totalRead)
                    if (read <= 0) break
                    totalRead += read
                }
                if (totalRead == length) buffer else buffer.copyOf(totalRead)
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun readFullBytesCapped(uriStr: String, capBytes: Int): ByteArray? {
        return try {
            openAnyInputStream(uriStr)?.use { input ->
                val out = ByteArrayOutputStream()
                val buf = ByteArray(32768)
                var total = 0
                while (true) {
                    val n = input.read(buf)
                    if (n <= 0) break
                    total += n
                    if (total > capBytes) return null
                    out.write(buf, 0, n)
                }
                out.toByteArray()
            }
        } catch (_: Exception) {
            null
        }
    }

    /**
     * The uris of files that are certainly gone, or in the system Trash.
     *
     * Anything in doubt is left out. Without permission, or with a card taken
     * out, a file that still exists looks the same as a deleted one.
     */
    private fun missingFiles(files: List<Map<String, Any?>>): List<String> {
        val mounted = Environment.getExternalStorageState() == Environment.MEDIA_MOUNTED
        val seesPlain = mounted && hasAllFilesAccess()
        val seesMedia = mounted && (hasAllFilesAccess() || requiredMediaPermissions().all {
            ContextCompat.checkSelfPermission(activity, it) == PackageManager.PERMISSION_GRANTED
        })
        val readableTrees = HashMap<Uri, Boolean>()
        return files.mapNotNull { file ->
            val uriStr = file["uri"] as? String ?: return@mapNotNull null
            val key = (file["physicalKey"] as? String).orEmpty()
            val gone = try {
                when {
                    isPlainPath(uriStr) -> {
                        val plain = toPlainFile(uriStr)
                        seesPlain &&
                            plain.absolutePath.startsWith("$INTERNAL_STORAGE_ROOT/") &&
                            !plain.exists()
                    }
                    uriStr.startsWith("content://media/") ->
                        seesMedia && key.startsWith("primary/") && isMediaGone(Uri.parse(uriStr))
                    else -> isDocumentGone(Uri.parse(uriStr), readableTrees)
                }
            } catch (_: Exception) {
                false
            }
            if (gone) uriStr else null
        }
    }

    private fun isMediaGone(uri: Uri): Boolean {
        val canTrash = Build.VERSION.SDK_INT >= Build.VERSION_CODES.R
        val column = if (canTrash) MediaStore.MediaColumns.IS_TRASHED else MediaStore.MediaColumns._ID
        return activity.contentResolver.query(uri, arrayOf(column), null, null, null)?.use { c ->
            !c.moveToFirst() || (canTrash && c.getInt(0) == 1)
        } ?: false
    }

    private fun isDocumentGone(uri: Uri, readableTrees: MutableMap<Uri, Boolean>): Boolean {
        if (DocumentFile.fromSingleUri(activity, uri)?.exists() != false) return false
        val root = DocumentsContract.buildDocumentUriUsingTree(
            uri,
            DocumentsContract.getTreeDocumentId(uri)
        )
        return readableTrees.getOrPut(root) {
            DocumentFile.fromSingleUri(activity, root)?.let { it.exists() && it.canRead() } ?: false
        }
    }

    private fun verifyFileIdentity(
        uriStr: String,
        expectedSize: Long,
        expectedModified: Long,
        expectedName: String? = null,
        expectedParentPath: String? = null
    ): Map<String, Any?> {
        return try {
            if (isPlainPath(uriStr)) {
                val file = toPlainFile(uriStr)
                if (!file.exists()) {
                    return mapOf("state" to "unavailable", "reason" to "File no longer exists.")
                }
                if (!file.canRead()) {
                    return mapOf("state" to "accessLost", "reason" to "Storage access was lost.")
                }
                return changedSince(expectedSize, expectedModified, file.length(), file.lastModified())
                    ?: mapOf("state" to "verified")
            }
            val uri = Uri.parse(uriStr)
            if (uriStr.startsWith("content://media/")) {
                val projection = mutableListOf(
                    MediaStore.MediaColumns.SIZE,
                    MediaStore.MediaColumns.DATE_MODIFIED,
                    MediaStore.MediaColumns.DISPLAY_NAME
                )
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    projection.add(MediaStore.MediaColumns.RELATIVE_PATH)
                }
                activity.contentResolver.query(uri, projection.toTypedArray(), null, null, null)?.use { c ->
                    if (!c.moveToFirst()) {
                        return mapOf("state" to "unavailable", "reason" to "File no longer exists.")
                    }
                    val size = c.getLong(0)
                    val mod = c.getLong(1) * 1000L
                    val actualName = c.getString(2)
                    val relPath = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && c.columnCount > 3) {
                        c.getString(3)?.trimEnd('/')
                    } else null
                    changedSince(expectedSize, expectedModified, size, mod)?.let { return it }
                    val nameChanged = !expectedName.isNullOrEmpty() &&
                        !actualName.isNullOrEmpty() &&
                        actualName != expectedName
                    val parentChanged = !expectedParentPath.isNullOrEmpty() &&
                        !relPath.isNullOrEmpty() &&
                        relPath != expectedParentPath.trimEnd('/')
                    if (nameChanged || parentChanged) {
                        val finalParent = relPath ?: expectedParentPath ?: ""
                        val finalParentName = finalParent.substringAfterLast('/').ifEmpty { finalParent }
                        return mapOf(
                            "state" to "relocated",
                            "name" to (actualName ?: expectedName ?: ""),
                            "parentPath" to finalParent,
                            "parentName" to finalParentName
                        )
                    }
                    return mapOf("state" to "verified")
                }
                noAnswer
            } else {
                val doc = DocumentFile.fromSingleUri(activity, uri)
                if (doc == null || !doc.exists()) {
                    return mapOf("state" to "unavailable", "reason" to "File is missing from its folder.")
                }
                if (!doc.canRead()) {
                    return mapOf("state" to "accessLost", "reason" to "Folder permission was lost.")
                }
                changedSince(expectedSize, expectedModified, doc.length(), doc.lastModified())
                    ?: mapOf("state" to "verified")
            }
        } catch (_: SecurityException) {
            mapOf("state" to "accessLost", "reason" to "Permission to access this file was revoked.")
        } catch (_: Exception) {
            noAnswer
        }
    }

    /** Not knowing is never reported as a file that is gone. */
    private val noAnswer = mapOf(
        "state" to "accessLost",
        "reason" to "Android did not answer about this file. Try again."
    )

    /** The "changed" state with the new values, or null when the file is as expected. */
    private fun changedSince(
        expectedSize: Long,
        expectedModified: Long,
        size: Long,
        modified: Long
    ): Map<String, Any?>? {
        val sameSize = expectedSize < 0 || size == expectedSize
        val sameDate = expectedModified <= 0 || modified <= 0 ||
            kotlin.math.abs(modified - expectedModified) <= 2000L
        return if (sameSize && sameDate) null
        else mapOf("state" to "changed", "sizeBytes" to size, "modifiedAt" to modified)
    }

    private fun isDestinationWritable(uriStr: String): Boolean {
        return try {
            if (isPlainPath(uriStr)) {
                val dir = toPlainFile(uriStr)
                return isAllowedSharedStoragePlainPath(dir) &&
                    dir.exists() && dir.isDirectory && dir.canWrite()
            }
            val doc = DocumentFile.fromTreeUri(activity, Uri.parse(uriStr))
            doc != null && doc.exists() && doc.canWrite()
        } catch (_: Exception) {
            false
        }
    }

    private fun createFolder(parentUriStr: String, name: String): Map<String, Any?> {
        if (isPlainPath(parentUriStr)) {
            val parent = toPlainFile(parentUriStr)
            if (!isAllowedSharedStoragePlainPath(parent) ||
                !parent.exists() || !parent.isDirectory || !parent.canWrite()
            ) {
                return mapOf("outcome" to "destinationUnavailable", "message" to "Folder is not writable.")
            }
            val target = File(parent, name)
            if (target.exists()) {
                return mapOf("outcome" to "nameConflict", "message" to "A folder named $name already exists.")
            }
            val ok = target.mkdirs()
            if (!ok) {
                return mapOf("outcome" to "failed", "message" to "Could not create folder.")
            }
            rescanPaths(target.absolutePath)
            return mapOf(
                "outcome" to "succeeded",
                "resultUri" to target.absolutePath,
                "resultName" to target.name
            )
        }
        val parent = DocumentFile.fromTreeUri(activity, Uri.parse(parentUriStr))
            ?: return mapOf("outcome" to "destinationUnavailable", "message" to "Folder is not writable.")
        if (parent.findFile(name) != null) {
            return mapOf("outcome" to "nameConflict", "message" to "A folder named $name already exists.")
        }
        val created = parent.createDirectory(name)
            ?: return mapOf("outcome" to "failed", "message" to "Could not create folder.")
        return mapOf(
            "outcome" to "succeeded",
            "resultUri" to created.uri.toString(),
            "resultName" to (created.name ?: name)
        )
    }

    private fun recreateFolder(uriStr: String): Map<String, Any?> {
        if (!isPlainPath(uriStr)) {
            return mapOf(
                "outcome" to "failed",
                "message" to "Only direct storage folders can be recreated automatically."
            )
        }
        val dir = toPlainFile(uriStr)
        if (!isAllowedSharedStoragePlainPath(dir)) {
            return mapOf(
                "outcome" to "destinationUnavailable",
                "message" to "Destination folder must be in shared storage."
            )
        }
        if (dir.exists() && dir.isDirectory) {
            return mapOf(
                "outcome" to "succeeded",
                "resultUri" to dir.absolutePath,
                "resultName" to dir.name
            )
        }
        val ok = try {
            dir.mkdirs()
        } catch (_: Exception) {
            false
        }
        return if (ok || (dir.exists() && dir.isDirectory)) {
            rescanPaths(dir.absolutePath)
            mapOf(
                "outcome" to "succeeded",
                "resultUri" to dir.absolutePath,
                "resultName" to dir.name
            )
        } else {
            mapOf("outcome" to "failed", "message" to "Could not recreate folder.")
        }
    }

    private fun renameEntry(uriStr: String, newName: String): Map<String, Any?> {
        if (isPlainPath(uriStr)) return renamePlainFile(toPlainFile(uriStr), newName)
        val uri = Uri.parse(uriStr)
        if (uriStr.startsWith("content://media/")) return renameMediaEntry(uri, newName)
        // A single-document DocumentFile cannot rename, so ask the provider.
        return try {
            val renamed = DocumentsContract.renameDocument(activity.contentResolver, uri, newName)
                ?: return mapOf("outcome" to "failed", "message" to "Android rejected the rename request.")
            val actualName = DocumentFile.fromSingleUri(activity, renamed)?.name ?: newName
            mapOf("outcome" to "succeeded", "resultName" to actualName, "resultUri" to renamed.toString())
        } catch (e: IllegalStateException) {
            mapOf("outcome" to "nameConflict", "message" to "$newName already exists.")
        } catch (e: SecurityException) {
            mapOf("outcome" to "accessLost", "message" to "Whittle can no longer change this folder.")
        } catch (e: Exception) {
            mapOf("outcome" to "failed", "message" to "This file can't be renamed here.")
        }
    }

    private fun renamePlainFile(file: File, newName: String): Map<String, Any?> {
        if (!file.exists()) {
            return mapOf("outcome" to "failed", "message" to "File no longer exists.")
        }
        val parent = file.parentFile
            ?: return mapOf("outcome" to "failed", "message" to "Parent folder unavailable.")
        val target = File(parent, newName)
        if (target.exists()) {
            return mapOf("outcome" to "nameConflict", "message" to "$newName already exists.")
        }
        val oldPath = file.absolutePath
        val ok = try {
            file.renameTo(target)
        } catch (_: SecurityException) {
            false
        }
        return if (ok) {
            rescanPaths(oldPath, target.absolutePath)
            mapOf(
                "outcome" to "succeeded",
                "resultName" to target.name,
                "resultUri" to target.absolutePath
            )
        } else {
            mapOf("outcome" to "failed", "message" to "Could not rename this file.")
        }
    }

    /** Renames a MediaStore item, keeping its URI where Android allows it. */
    private fun renameMediaEntry(uri: Uri, newName: String): Map<String, Any?> {
        @Suppress("DEPRECATION")
        val path = try {
            activity.contentResolver.query(
                uri, arrayOf(MediaStore.MediaColumns.DATA), null, null, null
            )?.use { c -> if (c.moveToFirst()) c.getString(0) else null }
        } catch (_: Exception) {
            null
        }
        val file = path?.let { File(it) }
        if (file != null && File(file.parentFile, newName).exists()) {
            return mapOf("outcome" to "nameConflict", "message" to "$newName already exists.")
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            // Older MediaStore does not move the file when its name changes.
            return if (file != null) renamePlainFile(file, newName)
            else mapOf("outcome" to "failed", "message" to "This file can't be renamed here.")
        }
        return try {
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, newName)
            }
            if (activity.contentResolver.update(uri, values, null, null) > 0) {
                mapOf("outcome" to "succeeded", "resultName" to newName, "resultUri" to uri.toString())
            } else {
                mapOf("outcome" to "failed", "message" to "Android rejected the rename request.")
            }
        } catch (e: SecurityException) {
            if (file != null && hasAllFilesAccess()) {
                renamePlainFile(file, newName)
            } else {
                mapOf(
                    "outcome" to "failed",
                    "message" to "Android only lets Whittle rename this with All files access."
                )
            }
        } catch (e: Exception) {
            mapOf("outcome" to "failed", "message" to "This file can't be renamed here.")
        }
    }

    private fun uniquePlainName(dir: File, original: String): String {
        val dot = original.lastIndexOf('.')
        val stem = if (dot > 0) original.substring(0, dot) else original
        val ext = if (dot > 0) original.substring(dot) else ""
        var counter = 1
        while (counter < 1000) {
            val candidate = "$stem ($counter)$ext"
            if (!File(dir, candidate).exists()) return candidate
            counter++
        }
        return "${stem}_${System.currentTimeMillis()}$ext"
    }

    /** When a file was last changed, or 0 when nothing says so. */
    private fun modifiedTimeOf(uriStr: String): Long = try {
        val uri = Uri.parse(uriStr)
        when {
            isPlainPath(uriStr) -> toPlainFile(uriStr).lastModified()
            uriStr.startsWith("content://media/") -> activity.contentResolver.query(
                uri, arrayOf(MediaStore.MediaColumns.DATE_MODIFIED), null, null, null
            )?.use { if (it.moveToFirst()) it.getLong(0) * 1000L else 0L } ?: 0L
            else -> DocumentFile.fromSingleUri(activity, uri)?.lastModified() ?: 0L
        }
    } catch (_: Exception) {
        0L
    }

    /**
     * Gives a moved file its own date back. Photos without a date inside, such
     * as screenshots, would count as taken today. Goes before the file gets its
     * name, because Android reads the date then. Without access to all files it
     * can be refused, and the file is still moved.
     */
    private fun keepDate(copy: File?, modified: Long) {
        if (copy == null || modified <= 0L) return
        try {
            copy.setLastModified(modified)
        } catch (_: Exception) {
        }
    }

    /** Where a file in an added folder is on internal storage or a card. */
    private fun plainFileOf(document: Uri): File? {
        if (document.authority != EXTERNAL_STORAGE_DOCUMENTS) return null
        val docId = try {
            DocumentsContract.getDocumentId(document)
        } catch (_: Exception) {
            return null
        }
        val volume = docId.substringBefore(':', "")
        val path = docId.substringAfter(':', "")
        if (volume.isEmpty() || path.isEmpty()) return null
        val root = if (volume == "primary") INTERNAL_STORAGE_ROOT else "/storage/$volume"
        return File(root, path)
    }

    private fun copyOrMoveToPlainDest(
        sourceUriStr: String,
        destDir: File,
        deleteSource: Boolean,
        conflict: String
    ): Map<String, Any?> {
        if (!isAllowedSharedStoragePlainPath(destDir)) {
            return mapOf(
                "outcome" to "destinationUnavailable",
                "message" to "Destination folder must be in shared storage."
            )
        }
        if (!destDir.exists() || !destDir.isDirectory || !destDir.canWrite()) {
            return mapOf(
                "outcome" to "destinationUnavailable",
                "message" to "Destination folder is no longer writable."
            )
        }
        val sourceIsPlain = isPlainPath(sourceUriStr)
        val sourceFile = if (sourceIsPlain) toPlainFile(sourceUriStr) else null
        val sourceUri = if (sourceIsPlain) null else Uri.parse(sourceUriStr)
        val originalName = sourceFile?.name
            ?: sourceUri?.let {
                DocumentFile.fromSingleUri(activity, it)?.name ?: queryDisplayName(it)
            }
            ?: "file"

        var targetName = originalName
        var targetFile = File(destDir, targetName)
        if (targetFile.exists()) {
            if (sourceFile != null && sourceFile.canonicalPath == targetFile.canonicalPath) {
                return mapOf("outcome" to "failed", "message" to "$originalName is already in this folder.")
            }
            when (conflict) {
                "ask" -> return mapOf("outcome" to "nameConflict", "message" to "$originalName already exists in destination.")
                "skip" -> return mapOf("outcome" to "succeeded", "resultName" to originalName, "resultUri" to targetFile.absolutePath)
                "keepBoth" -> {
                    targetName = uniquePlainName(destDir, originalName)
                    targetFile = File(destDir, targetName)
                }
            }
        }

        val tempFile = File(destDir, ".whittle-partial-${System.currentTimeMillis()}-$targetName")
        var promoted = false
        try {
            val sourceDigest = MessageDigest.getInstance("SHA-256")
            var copiedBytes = 0L
            val input = openAnyInputStream(sourceUriStr)
                ?: return mapOf("outcome" to "accessLost", "message" to "Cannot open source file.")
            input.use { inp ->
                tempFile.outputStream().use { out ->
                    val buf = ByteArray(262144)
                    while (true) {
                        val n = inp.read(buf)
                        if (n <= 0) break
                        sourceDigest.update(buf, 0, n)
                        out.write(buf, 0, n)
                        copiedBytes += n
                    }
                    out.flush()
                }
            }

            val destDigest = MessageDigest.getInstance("SHA-256")
            var verifiedBytes = 0L
            tempFile.inputStream().use { vin ->
                val buf = ByteArray(262144)
                while (true) {
                    val n = vin.read(buf)
                    if (n <= 0) break
                    destDigest.update(buf, 0, n)
                    verifiedBytes += n
                }
            }
            if (verifiedBytes != copiedBytes || !MessageDigest.isEqual(sourceDigest.digest(), destDigest.digest())) {
                return mapOf("outcome" to "failed", "message" to "Destination copy verification failed; source kept intact.")
            }
            if (deleteSource) keepDate(tempFile, modifiedTimeOf(sourceUriStr))

            if (conflict == "replace" && targetFile.exists()) {
                val parked = File(destDir, ".whittle-old-${System.currentTimeMillis()}-$targetName")
                if (!targetFile.renameTo(parked)) {
                    return mapOf("outcome" to "failed", "message" to "Could not replace existing $targetName.")
                }
                if (!tempFile.renameTo(targetFile)) {
                    parked.renameTo(targetFile)
                    return mapOf("outcome" to "failed", "message" to "Could not replace existing $targetName.")
                }
                parked.delete()
            } else if (!tempFile.renameTo(targetFile)) {
                return mapOf("outcome" to "failed", "message" to "Could not name copied file $targetName.")
            }
            promoted = true
        } catch (e: SecurityException) {
            return mapOf("outcome" to "accessLost", "message" to (e.message ?: "Source access lost."))
        } catch (e: Exception) {
            return mapOf("outcome" to "failed", "message" to (e.message ?: "Copy failed; source kept intact."))
        } finally {
            if (!promoted && tempFile.exists()) {
                try { tempFile.delete() } catch (_: Exception) {}
            }
        }

        val finalPath = targetFile.absolutePath
        if (deleteSource && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R &&
            sourceUriStr.startsWith("content://media/")
        ) {
            rescanPaths(finalPath)
            return mapOf(
                "outcome" to "copiedPendingSourceRemoval",
                "resultUri" to finalPath,
                "resultName" to targetName
            )
        }
        if (deleteSource) {
            val removed = try {
                if (sourceFile != null) {
                    sourceFile.delete()
                } else {
                    deleteUriQuietly(sourceUri!!)
                }
            } catch (_: Exception) {
                false
            }
            if (!removed) {
                rescanPaths(finalPath)
                return mapOf(
                    "outcome" to "needsInspection",
                    "message" to "Copied to the destination, but Android did not let Whittle remove the original.",
                    "resultUri" to finalPath,
                    "resultName" to targetName
                )
            }
            if (sourceFile != null) {
                rescanPaths(sourceFile.absolutePath, finalPath)
            } else {
                rescanPaths(finalPath)
            }
        } else {
            rescanPaths(finalPath)
        }
        return mapOf(
            "outcome" to "succeeded",
            "resultUri" to finalPath,
            "resultName" to targetName
        )
    }

    private fun copyOrMoveEntry(
        sourceUriStr: String,
        destUriStr: String,
        deleteSource: Boolean,
        conflict: String
    ): Map<String, Any?> {
        if (isPlainPath(destUriStr)) {
            return copyOrMoveToPlainDest(sourceUriStr, toPlainFile(destUriStr), deleteSource, conflict)
        }
        val sourceIsPlain = isPlainPath(sourceUriStr)
        val sourcePlainFile = if (sourceIsPlain) toPlainFile(sourceUriStr) else null
        val sourceUri = if (sourceIsPlain) Uri.fromFile(sourcePlainFile!!) else Uri.parse(sourceUriStr)
        val destDir = DocumentFile.fromTreeUri(activity, Uri.parse(destUriStr))
            ?: return mapOf("outcome" to "destinationUnavailable", "message" to "Destination folder is unavailable.")
        if (!destDir.exists() || !destDir.canWrite()) {
            return mapOf("outcome" to "destinationUnavailable", "message" to "Destination folder is no longer writable.")
        }

        val sourceDoc = if (sourceIsPlain) null else DocumentFile.fromSingleUri(activity, sourceUri)
        val originalName = sourcePlainFile?.name ?: sourceDoc?.name ?: queryDisplayName(sourceUri) ?: "file"
        val ext = originalName.substringAfterLast('.', "").lowercase()
        val mime = sourceDoc?.type
            ?: (if (!sourceIsPlain) activity.contentResolver.getType(sourceUri) else null)
            ?: (if (ext.isNotEmpty()) MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext) else null)
            ?: "application/octet-stream"

        var targetName = originalName
        var replaceExisting: DocumentFile? = null
        val existing = destDir.findFile(targetName)
        if (existing != null) {
            // Moving or copying a file onto itself must never touch it.
            if (!sourceIsPlain && isSamePhysicalFile(sourceUri, existing.uri)) {
                return mapOf("outcome" to "failed", "message" to "$originalName is already in this folder.")
            }
            when (conflict) {
                "ask" -> return mapOf("outcome" to "nameConflict", "message" to "$originalName already exists in destination.")
                "skip" -> return mapOf("outcome" to "succeeded", "resultName" to originalName)
                "replace" -> replaceExisting = existing
                "keepBoth" -> targetName = uniqueName(destDir, originalName)
            }
        }

        // Copy into a temporary file first so a failed or interrupted copy never
        // leaves a truncated file under the real name, and "replace" never
        // deletes the existing file before a verified copy exists.
        val tempName = ".whittle-partial-${System.currentTimeMillis()}-$targetName"
        val tempFile = destDir.createFile(mime, tempName)
            ?: return mapOf("outcome" to "failed", "message" to "Could not create destination file.")
        var tempPromoted = false
        try {
            val sourceDigest = MessageDigest.getInstance("SHA-256")
            var copiedBytes = 0L
            val input = openAnyInputStream(sourceUriStr)
                ?: return mapOf("outcome" to "accessLost", "message" to "Cannot open source file.")
            input.use { inp ->
                val output = activity.contentResolver.openOutputStream(tempFile.uri)
                    ?: return mapOf("outcome" to "failed", "message" to "Cannot open destination stream.")
                output.use { out ->
                    val buf = ByteArray(262144)
                    while (true) {
                        val n = inp.read(buf)
                        if (n <= 0) break
                        sourceDigest.update(buf, 0, n)
                        out.write(buf, 0, n)
                        copiedBytes += n
                    }
                    out.flush()
                }
            }

            val destDigest = MessageDigest.getInstance("SHA-256")
            var verifiedBytes = 0L
            val verifyIn = activity.contentResolver.openInputStream(tempFile.uri)
                ?: return mapOf("outcome" to "failed", "message" to "Could not read back the copy; source kept intact.")
            verifyIn.use { vin ->
                val buf = ByteArray(262144)
                while (true) {
                    val n = vin.read(buf)
                    if (n <= 0) break
                    destDigest.update(buf, 0, n)
                    verifiedBytes += n
                }
            }
            if (verifiedBytes != copiedBytes || !MessageDigest.isEqual(sourceDigest.digest(), destDigest.digest())) {
                return mapOf("outcome" to "failed", "message" to "Destination copy verification failed; source kept intact.")
            }
            if (deleteSource) keepDate(plainFileOf(tempFile.uri), modifiedTimeOf(sourceUriStr))

            // Promote the verified copy to its real name.
            if (replaceExisting != null) {
                val parkedName = ".whittle-old-${System.currentTimeMillis()}-$targetName"
                if (!replaceExisting.renameTo(parkedName)) {
                    return mapOf("outcome" to "failed", "message" to "Could not replace the existing $targetName.")
                }
                if (!tempFile.renameTo(targetName)) {
                    replaceExisting.renameTo(targetName) // put the original back
                    return mapOf("outcome" to "failed", "message" to "Could not replace the existing $targetName.")
                }
                replaceExisting.delete()
            } else if (!tempFile.renameTo(targetName)) {
                return mapOf("outcome" to "failed", "message" to "Could not name the copied file $targetName.")
            }
            tempPromoted = true
        } catch (e: SecurityException) {
            return mapOf("outcome" to "accessLost", "message" to (e.message ?: "Source access lost."))
        } catch (e: Exception) {
            return mapOf("outcome" to "failed", "message" to (e.message ?: "Copy failed; source kept intact."))
        } finally {
            if (!tempPromoted) {
                try { tempFile.delete() } catch (_: Exception) {}
            }
        }

        val finalUri = tempFile.uri.toString()
        if (deleteSource && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R &&
            sourceUriStr.startsWith("content://media/")
        ) {
            // Removing another app's media needs the user's consent; Dart asks
            // once for the whole batch of moved originals.
            return mapOf(
                "outcome" to "copiedPendingSourceRemoval",
                "resultUri" to finalUri,
                "resultName" to targetName
            )
        }
        if (deleteSource) {
            val removed = try {
                if (sourcePlainFile != null) {
                    val ok = sourcePlainFile.delete()
                    if (ok) rescanPaths(sourcePlainFile.absolutePath)
                    ok
                } else {
                    deleteUriQuietly(sourceUri)
                }
            } catch (_: Exception) {
                // RecoverableSecurityException (Android 10+ media the app does not own)
                // and any other refusal: the verified copy stays, the source stays.
                false
            }
            if (!removed) {
                return mapOf(
                    "outcome" to "needsInspection",
                    "message" to "Copied to the destination, but Android did not let Whittle remove the original.",
                    "resultUri" to finalUri,
                    "resultName" to targetName
                )
            }
        }

        return mapOf(
            "outcome" to "succeeded",
            "resultUri" to finalUri,
            "resultName" to targetName
        )
    }

    /** True when two URIs (SAF document or MediaStore item) name the same file on disk. */
    private fun isSamePhysicalFile(a: Uri, b: Uri): Boolean {
        if (a == b) return true
        val ka = physicalPathKey(a) ?: return false
        val kb = physicalPathKey(b) ?: return false
        return ka == kb
    }

    /** "volume:relative/path/name", lower-cased; null when it cannot be resolved. */
    private fun physicalPathKey(uri: Uri): String? {
        return try {
            if (DocumentsContract.isDocumentUri(activity, uri)) {
                DocumentsContract.getDocumentId(uri).lowercase()
            } else if (uri.toString().startsWith("content://media/") &&
                Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q
            ) {
                val proj = arrayOf(
                    MediaStore.MediaColumns.VOLUME_NAME,
                    MediaStore.MediaColumns.RELATIVE_PATH,
                    MediaStore.MediaColumns.DISPLAY_NAME
                )
                activity.contentResolver.query(uri, proj, null, null, null)?.use { c ->
                    if (!c.moveToFirst()) return null
                    val volume = c.getString(0) ?: return null
                    val rel = c.getString(1) ?: ""
                    val name = c.getString(2) ?: return null
                    val vol = if (volume == MediaStore.VOLUME_EXTERNAL_PRIMARY) "primary" else volume
                    "$vol:$rel$name".lowercase()
                }
            } else {
                null
            }
        } catch (_: Exception) {
            null
        }
    }

    private fun uniqueName(dir: DocumentFile, original: String): String {
        val dot = original.lastIndexOf('.')
        val stem = if (dot > 0) original.substring(0, dot) else original
        val ext = if (dot > 0) original.substring(dot) else ""
        var counter = 1
        while (counter < 1000) {
            val candidate = "$stem ($counter)$ext"
            if (dir.findFile(candidate) == null) return candidate
            counter++
        }
        return "${stem}_${System.currentTimeMillis()}$ext"
    }

    private fun queryDisplayName(uri: Uri): String? {
        activity.contentResolver.query(uri, arrayOf(MediaStore.MediaColumns.DISPLAY_NAME), null, null, null)?.use { c ->
            if (c.moveToFirst()) return c.getString(0)
        }
        return uri.lastPathSegment
    }

    private fun trashEntry(uriStr: String, result: MethodChannel.Result) {
        if (pendingTrashResult != null) {
            result.success(mapOf("outcome" to "failed", "message" to "Another Trash request is still open."))
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val resolvedUri: Uri? = when {
                uriStr.startsWith("content://media/") -> Uri.parse(uriStr)
                isPlainPath(uriStr) -> resolveMediaStoreUriForPlainPath(toPlainFile(uriStr))
                else -> null
            }
            if (resolvedUri != null) {
                try {
                    val pi = MediaStore.createTrashRequest(activity.contentResolver, listOf(resolvedUri), true)
                    pendingTrashResult = result
                    pendingTrashPlainPath = if (isPlainPath(uriStr)) toPlainFile(uriStr).absolutePath else null
                    activity.startIntentSenderForResult(pi.intentSender, REQ_TRASH_MEDIA, null, 0, 0, 0)
                    return
                } catch (_: Exception) {
                    pendingTrashResult = null
                    pendingTrashPlainPath = null
                    result.success(
                        mapOf(
                            "outcome" to "trashUnavailable",
                            "message" to "Trash is unavailable for this item."
                        )
                    )
                    return
                }
            }
        }
        result.success(
            mapOf(
                "outcome" to "trashUnavailable",
                "message" to "Move to Trash is not supported for this item."
            )
        )
    }

    /**
     * Trashes or deletes many MediaStore (and plain-path media) items behind one
     * system consent dialog on Android 11+. Below Android 11 there is no system
     * Trash and deletes go straight through, one by one.
     */
    private fun mediaBatch(op: String, uriStrs: List<String>, result: MethodChannel.Result) {
        if (pendingBatch != null || pendingTrashResult != null) {
            result.success(
                mapOf(
                    "consent" to false,
                    "outcomes" to uriStrs.associateWith {
                        mapOf("outcome" to "failed", "message" to "Another request is still open.")
                    }
                )
            )
            return
        }
        if (uriStrs.isEmpty()) {
            result.success(mapOf("consent" to true, "outcomes" to emptyMap<String, Any>()))
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            val resolvedMap = linkedMapOf<String, Uri>()
            val preSettled = linkedMapOf<String, Map<String, Any?>>()
            for (raw in uriStrs) {
                if (raw.startsWith("content://media/")) {
                    resolvedMap[raw] = Uri.parse(raw)
                } else if (isPlainPath(raw)) {
                    val resolved = resolveMediaStoreUriForPlainPath(toPlainFile(raw))
                    if (resolved != null) {
                        resolvedMap[raw] = resolved
                    } else if (op == "trash") {
                        preSettled[raw] = mapOf(
                            "outcome" to "trashUnavailable",
                            "message" to "Move to Trash is not supported for this file."
                        )
                    } else {
                        preSettled[raw] = deletePermanently(raw)
                    }
                } else {
                    preSettled[raw] = if (op == "trash") {
                        mapOf("outcome" to "trashUnavailable", "message" to "Trash is unavailable for this item.")
                    } else {
                        deletePermanently(raw)
                    }
                }
            }
            if (resolvedMap.isEmpty()) {
                result.success(mapOf("consent" to true, "outcomes" to preSettled))
                return
            }
            try {
                val uris = resolvedMap.values.toList()
                val pi = if (op == "trash") {
                    MediaStore.createTrashRequest(activity.contentResolver, uris, true)
                } else {
                    MediaStore.createDeleteRequest(activity.contentResolver, uris)
                }
                pendingBatch = PendingBatch(op, uriStrs, resolvedMap, preSettled, result)
                activity.startIntentSenderForResult(pi.intentSender, REQ_MEDIA_BATCH, null, 0, 0, 0)
            } catch (e: Exception) {
                pendingBatch = null
                val outcomes = linkedMapOf<String, Map<String, Any?>>()
                outcomes.putAll(preSettled)
                for (orig in resolvedMap.keys) {
                    outcomes[orig] = mapOf(
                        "outcome" to "failed",
                        "message" to (e.message ?: "Android rejected the request.")
                    )
                }
                result.success(mapOf("consent" to false, "outcomes" to outcomes))
            }
            return
        }
        runAsync(result) {
            mapOf(
                "consent" to true,
                "outcomes" to uriStrs.associateWith { uriStr ->
                    if (op == "trash") {
                        mapOf("outcome" to "trashUnavailable", "message" to "This Android version has no Trash.")
                    } else {
                        deletePermanently(uriStr)
                    }
                }
            )
        }
    }

    /** Checks what actually happened to one item after the consent dialog closed. */
    private fun settleBatchItem(op: String, uri: Uri): Map<String, Any?> {
        val state = mediaItemState(uri)
        val done = when (op) {
            "trash" -> state == "trashed" || state == "gone"
            else -> state == "gone"
        }
        return if (done) {
            mapOf("outcome" to "succeeded")
        } else {
            mapOf(
                "outcome" to "failed",
                "message" to if (op == "trash") "Not moved to Trash." else "Not deleted."
            )
        }
    }

    /** "present", "trashed" or "gone" for a MediaStore item. */
    private fun mediaItemState(uri: Uri): String {
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                val args = android.os.Bundle().apply {
                    putInt(MediaStore.QUERY_ARG_MATCH_TRASHED, MediaStore.MATCH_INCLUDE)
                }
                activity.contentResolver.query(
                    uri, arrayOf(MediaStore.MediaColumns.IS_TRASHED), args, null
                )?.use { c ->
                    if (!c.moveToFirst()) return "gone"
                    return if (c.getInt(0) == 1) "trashed" else "present"
                }
                "gone"
            } else {
                activity.contentResolver.query(uri, arrayOf(MediaStore.MediaColumns._ID), null, null, null)
                    ?.use { c -> if (c.moveToFirst()) "present" else "gone" } ?: "gone"
            }
        } catch (_: Exception) {
            "present"
        }
    }

    private fun deletePermanently(uriStr: String): Map<String, Any?> {
        if (isPlainPath(uriStr)) {
            val file = toPlainFile(uriStr)
            return try {
                val absPath = file.absolutePath
                val deleted = if (!file.exists()) true else file.delete()
                if (deleted) {
                    rescanPaths(absPath)
                    mapOf("outcome" to "succeeded")
                } else {
                    mapOf("outcome" to "failed", "message" to "Could not delete this file.")
                }
            } catch (e: SecurityException) {
                mapOf("outcome" to "accessLost", "message" to (e.message ?: "Permission denied."))
            } catch (e: Exception) {
                mapOf("outcome" to "failed", "message" to (e.message ?: "Could not delete this file."))
            }
        }
        val uri = Uri.parse(uriStr)
        return try {
            val deleted = deleteUriQuietly(uri)
            if (deleted) {
                mapOf("outcome" to "succeeded")
            } else {
                mapOf("outcome" to "failed", "message" to "Android denied deleting this file.")
            }
        } catch (e: SecurityException) {
            // Includes RecoverableSecurityException: media owned by another app
            // needs the user's consent, which the batched delete flow asks for.
            val isMedia = uriStr.startsWith("content://media/")
            mapOf(
                "outcome" to if (isMedia) "failed" else "accessLost",
                "message" to if (isMedia) {
                    "Android needs your permission to delete this file."
                } else {
                    e.message ?: "Permission denied."
                }
            )
        } catch (e: Exception) {
            mapOf("outcome" to "failed", "message" to (e.message ?: "Could not delete this file."))
        }
    }

    private fun deleteUriQuietly(uri: Uri): Boolean {
        val str = uri.toString()
        return if (str.startsWith("content://media/")) {
            activity.contentResolver.delete(uri, null, null) > 0
        } else {
            val doc = DocumentFile.fromSingleUri(activity, uri)
            doc?.delete() == true
        }
    }

    private fun openWith(uriStr: String, providedMime: String?): Boolean {
        return try {
            val uri = if (uriStr.startsWith("content://")) {
                Uri.parse(uriStr)
            } else {
                val file = File(uriStr)
                FileProvider.getUriForFile(activity, "${activity.packageName}.fileprovider", file)
            }
            val ext = MimeTypeMap.getFileExtensionFromUrl(uriStr)
            val mime = providedMime
                ?: activity.contentResolver.getType(uri)
                ?: MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext?.lowercase())
                ?: "*/*"
            val viewIntent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(uri, mime)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            val chooser = Intent.createChooser(viewIntent, "Open with")
            activity.startActivity(chooser)
            true
        } catch (_: Exception) {
            false
        }
    }
}
