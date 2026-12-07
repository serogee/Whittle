package dev.whittle.whittle

import android.Manifest
import android.app.Activity
import android.content.ContentUris
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.media.MediaMetadataRetriever
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.util.Size
import android.webkit.MimeTypeMap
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
import java.util.concurrent.Executors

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
        private const val HASH_BUFFER = 256 * 1024

        private const val MEDIASTORE_IMAGES_URI = "whittle://mediastore/images"
        private const val MEDIASTORE_VIDEOS_URI = "whittle://mediastore/videos"
        private const val MEDIASTORE_AUDIO_URI = "whittle://mediastore/audio"
    }

    private val channel = MethodChannel(messenger, CHANNEL)
    private val executor = Executors.newCachedThreadPool()
    private val mainHandler = Handler(Looper.getMainLooper())

    private var pendingTreeResult: MethodChannel.Result? = null
    private var pendingPermResult: MethodChannel.Result? = null
    private var pendingTrashResult: MethodChannel.Result? = null

    private class PendingBatch(
        val op: String,
        val uris: List<String>,
        val result: MethodChannel.Result
    )
    private var pendingBatch: PendingBatch? = null

    init {
        channel.setMethodCallHandler(this)
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        executor.shutdownNow()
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
            "listAllAccessibleFiles" -> runAsync(result) { listAllAccessibleFiles() }
            "getThumbnail" -> {
                val uriStr = call.argument<String>("uri") ?: ""
                val isVideo = call.argument<Boolean>("isVideo") ?: false
                val maxW = call.argument<Int>("maxWidth") ?: 360
                val maxH = call.argument<Int>("maxHeight") ?: 360
                runAsync(result) { loadThumbnail(uriStr, isVideo, maxW, maxH) }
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
            "checkDestinationAvailable" -> {
                val uriStr = call.argument<String>("uri") ?: ""
                runAsync(result) { isDestinationWritable(uriStr) }
            }
            "createFolder" -> {
                val parentUri = call.argument<String>("parentUri") ?: ""
                val name = call.argument<String>("name") ?: ""
                runAsync(result) { createFolder(parentUri, name) }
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

    private fun runAsync(result: MethodChannel.Result, block: () -> Any?) {
        executor.execute {
            try {
                val value = block()
                mainHandler.post { result.success(value) }
            } catch (e: Exception) {
                mainHandler.post {
                    result.error("WHITTLE_IO", e.message ?: "Storage error", null)
                }
            }
        }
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
                        mapOf(
                            "consent" to consent,
                            "outcomes" to batch.uris.associateWith { settleBatchItem(batch.op, it) }
                        )
                    }
                }
                return true
            }
            REQ_TRASH_MEDIA -> {
                val res = pendingTrashResult
                pendingTrashResult = null
                if (resultCode == Activity.RESULT_OK) {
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
        val locations = mutableListOf<Map<String, Any?>>()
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
            val docId = DocumentsContract.getTreeDocumentId(uri)
            docId.replace("primary:", "Internal Storage/").replace(":", "/")
        } catch (_: Exception) {
            uri.lastPathSegment ?: uri.toString()
        }
    }

    private fun listDirectory(uriStr: String, recursive: Boolean): List<Map<String, Any?>> {
        return when (uriStr) {
            MEDIASTORE_IMAGES_URI -> queryMediaStore(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, "Images")
            MEDIASTORE_VIDEOS_URI -> queryMediaStore(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, "Videos")
            MEDIASTORE_AUDIO_URI -> queryMediaStore(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, "Audio")
            else -> listSafDirectory(Uri.parse(uriStr), recursive)
        }
    }

    private fun listAllAccessibleFiles(): List<Map<String, Any?>> {
        val result = mutableListOf<Map<String, Any?>>()
        if (hasMediaPermission()) {
            result.addAll(queryMediaStore(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, "Images"))
            result.addAll(queryMediaStore(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, "Videos"))
            result.addAll(queryMediaStore(MediaStore.Audio.Media.EXTERNAL_CONTENT_URI, "Audio"))
        }
        for (perm in activity.contentResolver.persistedUriPermissions) {
            result.addAll(listSafDirectory(perm.uri, recursive = true))
        }
        return result
    }

    private fun queryMediaStore(collection: Uri, fallbackFolder: String): List<Map<String, Any?>> {
        val list = mutableListOf<Map<String, Any?>>()
        val projection = mutableListOf(
            MediaStore.MediaColumns._ID,
            MediaStore.MediaColumns.DISPLAY_NAME,
            MediaStore.MediaColumns.SIZE,
            MediaStore.MediaColumns.DATE_MODIFIED,
            MediaStore.MediaColumns.MIME_TYPE
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            projection.add(MediaStore.MediaColumns.RELATIVE_PATH)
            projection.add(MediaStore.MediaColumns.VOLUME_NAME)
        }
        if (collection != MediaStore.Images.Media.EXTERNAL_CONTENT_URI) {
            projection.add(MediaStore.MediaColumns.DURATION)
        }
        val sort = "${MediaStore.MediaColumns.DATE_MODIFIED} DESC"
        activity.contentResolver.query(collection, projection.toTypedArray(), null, null, sort)?.use { cursor ->
            val idIdx = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns._ID)
            val nameIdx = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns.DISPLAY_NAME)
            val sizeIdx = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns.SIZE)
            val modIdx = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns.DATE_MODIFIED)
            val mimeIdx = cursor.getColumnIndexOrThrow(MediaStore.MediaColumns.MIME_TYPE)
            val relIdx = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                cursor.getColumnIndex(MediaStore.MediaColumns.RELATIVE_PATH)
            } else -1
            val durIdx = cursor.getColumnIndex(MediaStore.MediaColumns.DURATION)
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
                val itemUri = ContentUris.withAppendedId(collection, id)
                val parentPath = (relPath ?: "Shared Media/$fallbackFolder").trimEnd('/')
                val parentName = parentPath.substringAfterLast('/').ifEmpty { fallbackFolder }
                val volume = if (volIdx >= 0) cursor.getString(volIdx) else null
                val physicalKey = canonicalKey(volume, "$parentPath/$name", size)

                list.add(
                    mapOf(
                        "id" to itemUri.toString(),
                        "uri" to itemUri.toString(),
                        "physicalKey" to physicalKey,
                        "name" to name,
                        "parentPath" to parentPath,
                        "parentName" to parentName,
                        "sizeBytes" to size,
                        "modifiedAt" to (modSec * 1000L),
                        "durationMs" to duration,
                        "mimeType" to mime,
                        "isDirectory" to false,
                        "isAccessible" to true,
                        "sourceType" to "mediaStore",
                        "headerBytes" to maybeReadHeader(name, itemUri)
                    )
                )
            }
        }
        return list
    }

    private fun listSafDirectory(uri: Uri, recursive: Boolean): List<Map<String, Any?>> {
        val root = DocumentFile.fromTreeUri(activity, uri)
            ?: DocumentFile.fromSingleUri(activity, uri)
            ?: return emptyList()
        if (!root.exists()) return emptyList()
        val basePath = readableSafPath(uri).trimEnd('/')
        val results = mutableListOf<Map<String, Any?>>()
        walkSaf(root, basePath, recursive, results, depth = 0)
        return results
    }

    private fun walkSaf(
        dir: DocumentFile,
        currentPath: String,
        recursive: Boolean,
        out: MutableList<Map<String, Any?>>,
        depth: Int
    ) {
        if (depth > 12) return
        val parentName = currentPath.substringAfterLast('/').ifEmpty { dir.name ?: "Folder" }
        val children = try {
            dir.listFiles()
        } catch (_: Exception) {
            emptyArray()
        }
        for (child in children) {
            val name = child.name ?: continue
            val isDir = child.isDirectory
            val fullPath = "$currentPath/$name"
            if (isDir) {
                if (!recursive) {
                    out.add(
                        mapOf(
                            "id" to child.uri.toString(),
                            "uri" to child.uri.toString(),
                            "physicalKey" to fullPath.lowercase(),
                            "name" to name,
                            "parentPath" to currentPath,
                            "parentName" to parentName,
                            "sizeBytes" to 0L,
                            "modifiedAt" to child.lastModified(),
                            "durationMs" to null,
                            "mimeType" to null,
                            "isDirectory" to true,
                            "isAccessible" to child.canRead(),
                            "sourceType" to "saf"
                        )
                    )
                } else {
                    walkSaf(child, fullPath, true, out, depth + 1)
                }
            } else {
                val size = child.length()
                val normalizedKey = safCanonicalKey(fullPath, size)
                val mime = child.type
                val duration = maybeReadSafDuration(name, mime, child.uri)
                val extraMeta = maybeReadApkMeta(name, child.uri)
                out.add(
                    mapOf(
                        "id" to child.uri.toString(),
                        "uri" to child.uri.toString(),
                        "physicalKey" to normalizedKey,
                        "name" to name,
                        "parentPath" to currentPath,
                        "parentName" to parentName,
                        "sizeBytes" to size,
                        "modifiedAt" to child.lastModified(),
                        "durationMs" to duration,
                        "mimeType" to mime,
                        "isDirectory" to false,
                        "isAccessible" to child.canRead(),
                        "sourceType" to "saf",
                        "headerBytes" to maybeReadHeader(name, child.uri),
                        "extraMeta" to extraMeta
                    )
                )
            }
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

    private fun maybeReadHeader(name: String, uri: Uri): ByteArray? {
        val lower = name.lowercase()
        if (!lower.endsWith(".ts") && !lower.endsWith(".webp")) return null
        return readByteRange(uri.toString(), 0L, 400)
    }

    private fun loadThumbnail(uriStr: String, isVideo: Boolean, maxW: Int, maxH: Int): ByteArray? {
        val uri = Uri.parse(uriStr)
        return try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && uriStr.startsWith("content://media/")) {
                val bmp = activity.contentResolver.loadThumbnail(uri, Size(maxW, maxH), null)
                return compressBitmap(bmp)
            }
            if (isVideo) {
                val retriever = MediaMetadataRetriever()
                try {
                    retriever.setDataSource(activity, uri)
                    val frame = retriever.getFrameAtTime(0)
                    if (frame != null) {
                        val scaled = scaleBitmap(frame, maxW, maxH)
                        return compressBitmap(scaled)
                    }
                } finally {
                    retriever.release()
                }
                return null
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
            compressBitmap(bmp)
        } catch (_: Exception) {
            null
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
        bmp.compress(Bitmap.CompressFormat.JPEG, 82, out)
        return out.toByteArray()
    }

    /** SHA-256 of a whole file in 256 KB reads; null when it can't be read. */
    private fun sha256Of(uriStr: String): String? {
        return try {
            val digest = MessageDigest.getInstance("SHA-256")
            activity.contentResolver.openInputStream(Uri.parse(uriStr))?.use { input ->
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
            val resolver = activity.contentResolver
            val inA = resolver.openInputStream(Uri.parse(a)) ?: return false
            inA.use {
                val inB = resolver.openInputStream(Uri.parse(b)) ?: return false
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
        val uri = Uri.parse(uriStr)
        return try {
            activity.contentResolver.openInputStream(uri)?.use { input ->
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
        val uri = Uri.parse(uriStr)
        return try {
            activity.contentResolver.openInputStream(uri)?.use { input ->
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

    private fun verifyFileIdentity(
        uriStr: String,
        expectedSize: Long,
        expectedModified: Long,
        expectedName: String? = null,
        expectedParentPath: String? = null
    ): Map<String, Any?> {
        val uri = Uri.parse(uriStr)
        return try {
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
                    if (expectedSize >= 0 && size != expectedSize) {
                        return mapOf("state" to "unavailable", "reason" to "File size changed since review.")
                    }
                    if (expectedModified > 0 && kotlin.math.abs(mod - expectedModified) > 2000L) {
                        return mapOf("state" to "unavailable", "reason" to "File was modified externally.")
                    }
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
                mapOf("state" to "unavailable", "reason" to "File could not be queried.")
            } else {
                val doc = DocumentFile.fromSingleUri(activity, uri)
                if (doc == null || !doc.exists()) {
                    return mapOf("state" to "unavailable", "reason" to "File is missing from its folder.")
                }
                if (!doc.canRead()) {
                    return mapOf("state" to "accessLost", "reason" to "Folder permission was lost.")
                }
                if (expectedSize >= 0 && doc.length() != expectedSize) {
                    return mapOf("state" to "unavailable", "reason" to "File size changed since review.")
                }
                mapOf("state" to "verified")
            }
        } catch (_: SecurityException) {
            mapOf("state" to "accessLost", "reason" to "Permission to access this file was revoked.")
        } catch (e: Exception) {
            mapOf("state" to "unavailable", "reason" to (e.message ?: "File unavailable."))
        }
    }

    private fun isDestinationWritable(uriStr: String): Boolean {
        return try {
            val doc = DocumentFile.fromTreeUri(activity, Uri.parse(uriStr))
            doc != null && doc.exists() && doc.canWrite()
        } catch (_: Exception) {
            false
        }
    }

    private fun createFolder(parentUriStr: String, name: String): Map<String, Any?> {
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

    private fun renameEntry(uriStr: String, newName: String): Map<String, Any?> {
        val doc = DocumentFile.fromSingleUri(activity, Uri.parse(uriStr))
            ?: return mapOf("outcome" to "failed", "message" to "File cannot be renamed here.")
        val ok = doc.renameTo(newName)
        return if (ok) {
            mapOf("outcome" to "succeeded", "resultName" to newName, "resultUri" to doc.uri.toString())
        } else {
            mapOf("outcome" to "failed", "message" to "Android rejected the rename request.")
        }
    }

    private fun copyOrMoveEntry(
        sourceUriStr: String,
        destUriStr: String,
        deleteSource: Boolean,
        conflict: String
    ): Map<String, Any?> {
        val sourceUri = Uri.parse(sourceUriStr)
        val destDir = DocumentFile.fromTreeUri(activity, Uri.parse(destUriStr))
            ?: return mapOf("outcome" to "destinationUnavailable", "message" to "Destination folder is unavailable.")
        if (!destDir.exists() || !destDir.canWrite()) {
            return mapOf("outcome" to "destinationUnavailable", "message" to "Destination folder is no longer writable.")
        }

        val sourceDoc = DocumentFile.fromSingleUri(activity, sourceUri)
        val originalName = sourceDoc?.name ?: queryDisplayName(sourceUri) ?: "file"
        val mime = sourceDoc?.type ?: activity.contentResolver.getType(sourceUri) ?: "application/octet-stream"

        var targetName = originalName
        var replaceExisting: DocumentFile? = null
        val existing = destDir.findFile(targetName)
        if (existing != null) {
            // Moving or copying a file onto itself must never touch it.
            if (isSamePhysicalFile(sourceUri, existing.uri)) {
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
            val input = activity.contentResolver.openInputStream(sourceUri)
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
                deleteUriQuietly(sourceUri)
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
        val uri = Uri.parse(uriStr)
        if (pendingTrashResult != null) {
            result.success(mapOf("outcome" to "failed", "message" to "Another Trash request is still open."))
            return
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R && uriStr.startsWith("content://media/")) {
            try {
                val pi = MediaStore.createTrashRequest(activity.contentResolver, listOf(uri), true)
                pendingTrashResult = result
                activity.startIntentSenderForResult(pi.intentSender, REQ_TRASH_MEDIA, null, 0, 0, 0)
                return
            } catch (_: Exception) {
                result.success(
                    mapOf(
                        "outcome" to "trashUnavailable",
                        "message" to "Trash is unavailable for this item."
                    )
                )
                return
            }
        }
        result.success(
            mapOf(
                "outcome" to "trashUnavailable",
                "message" to "Move to Trash is not supported for this folder."
            )
        )
    }

    /**
     * Trashes or deletes many MediaStore items behind one system consent dialog
     * (Android 11+). Below Android 11 there is no system Trash and deletes go
     * straight through, one by one.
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
            try {
                val uris = uriStrs.map { Uri.parse(it) }
                val pi = if (op == "trash") {
                    MediaStore.createTrashRequest(activity.contentResolver, uris, true)
                } else {
                    MediaStore.createDeleteRequest(activity.contentResolver, uris)
                }
                pendingBatch = PendingBatch(op, uriStrs, result)
                activity.startIntentSenderForResult(pi.intentSender, REQ_MEDIA_BATCH, null, 0, 0, 0)
            } catch (e: Exception) {
                pendingBatch = null
                result.success(
                    mapOf(
                        "consent" to false,
                        "outcomes" to uriStrs.associateWith {
                            mapOf("outcome" to "failed", "message" to (e.message ?: "Android rejected the request."))
                        }
                    )
                )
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
    private fun settleBatchItem(op: String, uriStr: String): Map<String, Any?> {
        val state = mediaItemState(Uri.parse(uriStr))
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
