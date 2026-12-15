package com.hanassik.hanassik

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            PICKER_CACHE_CHANNEL,
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getAppCacheDir" -> {
                    result.success(
                        runCatching { applicationContext.cacheDir.canonicalPath }.getOrNull(),
                    )
                }
                "getPickerCacheDir" -> {
                    result.success(
                        runCatching {
                            File(applicationContext.cacheDir, "file_picker").canonicalPath
                        }.getOrNull(),
                    )
                }
                "clearPickerCache" -> {
                    result.success(clearPickerCache(applicationContext.cacheDir))
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun clearPickerCache(appCacheDir: File): Boolean {
        return try {
            val canonicalCacheDir = appCacheDir.canonicalFile
            val pickerRoot = File(canonicalCacheDir, "file_picker").canonicalFile
            if (!isWithinDirectory(canonicalCacheDir, pickerRoot)) {
                return false
            }
            if (!pickerRoot.exists()) {
                return true
            }
            deleteChildrenWithinRoot(pickerRoot, pickerRoot)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun deleteChildrenWithinRoot(root: File, current: File) {
        val currentCanonical = current.canonicalFile
        val children = current.listFiles() ?: return
        for (child in children) {
            val expectedPath = File(currentCanonical, child.name).path
            val canonicalChild = child.canonicalFile
            if (canonicalChild.path != expectedPath) {
                continue
            }
            if (!isWithinDirectory(root, canonicalChild)) {
                continue
            }
            if (child.isDirectory) {
                deleteChildrenWithinRoot(root, child)
            }
            child.delete()
        }
    }

    companion object {
        private const val PICKER_CACHE_CHANNEL = "com.hanassik.hanassik/picker_cache"

        internal fun isWithinDirectory(root: File, target: File): Boolean {
            val rootPath = root.canonicalPath
            val targetPath = target.canonicalPath
            val prefix = if (rootPath.endsWith(File.separator)) {
                rootPath
            } else {
                rootPath + File.separator
            }
            return targetPath.startsWith(prefix)
        }
    }
}
