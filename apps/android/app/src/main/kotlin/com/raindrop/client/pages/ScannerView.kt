package com.raindrop.client.pages

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.compose.CameraXViewfinder
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.ImageProxy
import androidx.camera.core.InitializationException
import androidx.camera.core.Preview
import androidx.camera.core.SurfaceRequest
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.lifecycle.awaitInstance
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextAlign
import androidx.core.content.ContextCompat
import androidx.lifecycle.LifecycleOwner
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.raindrop.client.look.Corner
import com.raindrop.client.look.Gap
import java.util.concurrent.Executors
import kotlinx.coroutines.awaitCancellation
import uniffi.raindrop_app.readQr

/** What the camera sees, square, telling of each code in it once. [without] is said when there is no camera to use. */
@Composable
fun ScannerView(without: String, modifier: Modifier = Modifier, found: (String) -> Unit) {
    val context = LocalContext.current
    val owner = LocalLifecycleOwner.current
    val tell by rememberUpdatedState(found)
    var isAllowed by remember { mutableStateOf(mayUseCamera(context)) }
    var isRefused by remember { mutableStateOf(false) }
    var picture by remember { mutableStateOf<SurfaceRequest?>(null) }
    val ask = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) {
        isAllowed = it
        isRefused = !it
    }
    LaunchedEffect(isAllowed) {
        if (isAllowed) {
            isRefused = !scan(context, owner, { picture = it }) { tell(it) }
        } else {
            ask.launch(Manifest.permission.CAMERA)
        }
    }
    Box(
        modifier.fillMaxWidth().aspectRatio(1f).clip(Corner.card)
            .background(MaterialTheme.colorScheme.surfaceContainerHighest),
        Alignment.Center,
    ) {
        val shown = picture
        when {
            isRefused -> Text(
                without,
                Modifier.padding(Gap.xl),
                textAlign = TextAlign.Center,
                style = MaterialTheme.typography.bodyMedium,
            )
            shown == null -> CircularProgressIndicator()
            else -> CameraXViewfinder(shown)
        }
    }
}

private fun mayUseCamera(context: Context) =
    context.checkSelfPermission(Manifest.permission.CAMERA) == PackageManager.PERMISSION_GRANTED

/** Goes on for as long as it is waited for. Returns false when there is no camera. */
private suspend fun scan(
    context: Context,
    owner: LifecycleOwner,
    show: (SurfaceRequest) -> Unit,
    found: (String) -> Unit,
): Boolean {
    val cameras = try {
        ProcessCameraProvider.awaitInstance(context)
    } catch (_: InitializationException) {
        return false
    }
    val back = CameraSelector.DEFAULT_BACK_CAMERA
    val camera = if (cameras.hasCamera(back)) back else CameraSelector.DEFAULT_FRONT_CAMERA
    if (!cameras.hasCamera(camera)) return false

    val preview = Preview.Builder().build().apply { setSurfaceProvider(show) }
    val reading = Executors.newSingleThreadExecutor()
    val main = ContextCompat.getMainExecutor(context)
    var last: String? = null
    // Of the pictures that arrive while one is read, only the newest is kept.
    val codes = ImageAnalysis.Builder().build().apply {
        setAnalyzer(reading) { picture ->
            val text = picture.use(::codeIn)
            if (text != null && text != last) {
                last = text
                main.execute { found(text) }
            }
        }
    }
    try {
        cameras.bindToLifecycle(owner, camera, preview, codes)
        awaitCancellation()
    } finally {
        cameras.unbind(preview, codes)
        reading.shutdown()
    }
}

private fun codeIn(picture: ImageProxy): String? {
    val light = picture.planes[0]
    return readQr(light.buffer, picture.width.toUInt(), picture.height.toUInt(), light.rowStride.toUInt())
}
