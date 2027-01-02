package com.movelook.platform.qr

import android.graphics.ImageFormat
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.google.zxing.BarcodeFormat
import com.google.zxing.BinaryBitmap
import com.google.zxing.DecodeHintType
import com.google.zxing.EncodeHintType
import com.google.zxing.PlanarYUVLuminanceSource
import com.google.zxing.qrcode.QRCodeReader
import com.google.zxing.qrcode.QRCodeWriter
import com.google.zxing.common.HybridBinarizer
import com.movelook.ui.theme.LocalMoveLookMotion
import com.movelook.ui.theme.MoveLookColors
import java.util.EnumMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Native Compose QR renderer powered by ZXing QRCodeWriter (no WebView, no static sample image in production).
 */
@Composable
fun RealQrCodeCard(
    payload: String,
    boxSizeDp: Dp,
    paddingDp: Dp,
    modifier: Modifier = Modifier,
) {
    val matrix = remember(payload) {
        val hints = EnumMap<EncodeHintType, Any>(EncodeHintType::class.java).apply {
            put(EncodeHintType.CHARACTER_SET, "UTF-8")
            put(EncodeHintType.MARGIN, 1)
        }
        QRCodeWriter().encode(payload, BarcodeFormat.QR_CODE, 0, 0, hints)
    }

    val shape = RoundedCornerShape(24.dp)
    Box(
        modifier = modifier
            .shadow(
                elevation = 16.dp,
                shape = shape,
                ambientColor = Color(0x173264AC),
                spotColor = Color(0x223264AC),
            )
            .clip(shape)
            .background(Color.White)
            .padding(paddingDp),
    ) {
        Canvas(modifier = Modifier.fillMaxSize()) {
            val cols = matrix.width
            val rows = matrix.height
            if (cols <= 0 || rows <= 0) return@Canvas
            val cellW = size.width / cols.toFloat()
            val cellH = size.height / rows.toFloat()
            val qrColor = Color(0xFF183655)
            for (y in 0 until rows) {
                for (x in 0 until cols) {
                    if (matrix.get(x, y)) {
                        drawRect(
                            color = qrColor,
                            topLeft = Offset(x * cellW, y * cellH),
                            size = Size(cellW + 0.35f, cellH + 0.35f),
                        )
                    }
                }
            }
        }
    }
}

/**
 * Live CameraX + ZXing QR viewfinder inside V31 .code.reader styling
 * (24dp corner radius, #4C9BFF outer frame at 8dp offset, animated 2.3s sweep line).
 */
@Composable
fun LiveCameraQrReader(
    boxSizeDp: Dp,
    paddingDp: Dp,
    enableLiveCamera: Boolean,
    fallbackQrPayloadForUiTest: String? = null,
    onQrDecoded: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val reduceMotion = LocalMoveLookMotion.current.reduceMotion
    val outerShape = RoundedCornerShape(32.dp)
    val cardShape = RoundedCornerShape(24.dp)

    Box(modifier = modifier) {
        // Outer outline offset 8dp matching .reader { outline: 2px solid #4c9bff; outline-offset: 8px }
        Box(
            modifier = Modifier
                .offset(x = (-8).dp, y = (-8).dp)
                .fillMaxSize()
                .padding(0.dp),
        )
        Box(
            modifier = Modifier
                .fillMaxSize()
                .shadow(
                    elevation = 16.dp,
                    shape = cardShape,
                    ambientColor = Color(0x173264AC),
                    spotColor = Color(0x223264AC),
                )
                .border(width = 2.dp, color = MoveLookColors.ReaderOutline, shape = cardShape)
                .clip(cardShape)
                .background(Color.White),
        ) {
            if (enableLiveCamera) {
                CameraXPreviewAndAnalyzer(onQrDecoded = onQrDecoded)
            } else if (fallbackQrPayloadForUiTest != null) {
                Box(modifier = Modifier.fillMaxSize().padding(paddingDp)) {
                    val matrix = remember(fallbackQrPayloadForUiTest) {
                        val hints = EnumMap<EncodeHintType, Any>(EncodeHintType::class.java).apply {
                            put(EncodeHintType.CHARACTER_SET, "UTF-8")
                            put(EncodeHintType.MARGIN, 1)
                        }
                        QRCodeWriter().encode(fallbackQrPayloadForUiTest, BarcodeFormat.QR_CODE, 0, 0, hints)
                    }
                    Canvas(modifier = Modifier.fillMaxSize()) {
                        val cols = matrix.width
                        val rows = matrix.height
                        val cellW = size.width / cols.toFloat()
                        val cellH = size.height / rows.toFloat()
                        val qrColor = Color(0xFF183655)
                        for (y in 0 until rows) {
                            for (x in 0 until cols) {
                                if (matrix.get(x, y)) {
                                    drawRect(
                                        color = qrColor,
                                        topLeft = Offset(x * cellW, y * cellH),
                                        size = Size(cellW + 0.35f, cellH + 0.35f),
                                    )
                                }
                            }
                        }
                    }
                }
            }

            if (!reduceMotion) {
                val inf = rememberInfiniteTransition(label = "qrSweep")
                val sweepFrac by inf.animateFloat(
                    initialValue = 0f,
                    targetValue = 1f,
                    animationSpec = infiniteRepeatable(
                        animation = tween(durationMillis = 2300, easing = LinearEasing),
                        repeatMode = RepeatMode.Reverse,
                    ),
                    label = "qrSweepY",
                )
                Box(
                    modifier = Modifier
                        .offset(y = (boxSizeDp - 2.dp) * sweepFrac)
                        .fillMaxWidth()
                        .height(2.dp)
                        .background(MoveLookColors.ReaderSweep),
                )
            } else {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(2.dp)
                        .background(MoveLookColors.ReaderSweep),
                )
            }
        }
    }
}

@Composable
private fun CameraXPreviewAndAnalyzer(
    onQrDecoded: (String) -> Unit,
) {
    val context = LocalContext.current
    val lifecycleOwner = LocalLifecycleOwner.current
    val previewView = remember {
        PreviewView(context).apply {
            implementationMode = PreviewView.ImplementationMode.COMPATIBLE
            scaleType = PreviewView.ScaleType.FILL_CENTER
        }
    }
    val executor = remember { Executors.newSingleThreadExecutor() }
    val delivered = remember { AtomicBoolean(false) }

    DisposableEffect(lifecycleOwner) {
        val future = ProcessCameraProvider.getInstance(context)
        val mainExec = ContextCompat.getMainExecutor(context)
        val reader = QRCodeReader()
        val hints = EnumMap<DecodeHintType, Any>(DecodeHintType::class.java).apply {
            put(DecodeHintType.CHARACTER_SET, "UTF-8")
            put(DecodeHintType.TRY_HARDER, true)
        }

        future.addListener({
            try {
                val provider = future.get()
                val preview = Preview.Builder().build().also {
                    it.surfaceProvider = previewView.surfaceProvider
                }
                val analysis = ImageAnalysis.Builder()
                    .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
                    .build()
                analysis.setAnalyzer(executor) { imageProxy ->
                    try {
                        if (!delivered.get() && imageProxy.format == ImageFormat.YUV_420_888) {
                            val plane = imageProxy.planes[0]
                            val buf = plane.buffer
                            buf.rewind()
                            val bytes = ByteArray(buf.remaining())
                            buf.get(bytes)
                            val w = imageProxy.width
                            val h = imageProxy.height
                            val rowStride = plane.rowStride
                            val yData = if (rowStride == w) {
                                bytes
                            } else {
                                val tight = ByteArray(w * h)
                                for (row in 0 until h) {
                                    val srcPos = row * rowStride
                                    if (srcPos + w <= bytes.size) {
                                        System.arraycopy(bytes, srcPos, tight, row * w, w)
                                    }
                                }
                                tight
                            }
                            val source = PlanarYUVLuminanceSource(
                                yData, w, h, 0, 0, w, h, false
                            )
                            val bitmap = BinaryBitmap(HybridBinarizer(source))
                            val result = try {
                                reader.decode(bitmap, hints)
                            } catch (_: Exception) {
                                null
                            } finally {
                                reader.reset()
                            }
                            val text = result?.text
                            if (!text.isNullOrBlank() && delivered.compareAndSet(false, true)) {
                                mainExec.execute { onQrDecoded(text) }
                            }
                        }
                    } finally {
                        imageProxy.close()
                    }
                }
                provider.unbindAll()
                provider.bindToLifecycle(
                    lifecycleOwner,
                    CameraSelector.DEFAULT_BACK_CAMERA,
                    preview,
                    analysis,
                )
            } catch (_: Exception) {
                // Camera unavailable on headless/emulator without virtual camera
            }
        }, mainExec)

        onDispose {
            executor.shutdownNow()
            if (future.isDone) {
                runCatching { future.get()?.unbindAll() }
            } else {
                future.addListener({ runCatching { future.get()?.unbindAll() } }, mainExec)
            }
        }
    }

    AndroidView(
        factory = { previewView },
        modifier = Modifier.fillMaxSize(),
    )
}
