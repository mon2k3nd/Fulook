package com.fulook.fulook

import android.graphics.SurfaceTexture
import android.opengl.EGL14
import android.opengl.EGLConfig
import android.opengl.EGLContext
import android.opengl.EGLDisplay
import android.opengl.EGLExt
import android.opengl.EGLSurface
import android.opengl.GLES11Ext
import android.opengl.GLES20
import android.opengl.Matrix
import android.os.Handler
import android.os.HandlerThread
import android.view.Surface
import androidx.camera.core.SurfaceOutput
import androidx.camera.core.SurfaceProcessor
import androidx.camera.core.SurfaceRequest
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.nio.FloatBuffer
import java.util.concurrent.Executor
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Single-session zero-copy GPU [SurfaceProcessor] for CameraX Preview.
 *
 * Receives one camera frame as an `OES_EGL_image_external` texture and blits it:
 * 1. To CameraX's primary [SurfaceOutput] (the inner `PreviewView`), preserving
 *    exact sensor-to-view transforms and tap-to-focus metering.
 * 2. Simultaneously to an optional secondary [Surface] (the outer cover display
 *    provided by Jetpack `WindowAreaSessionPresenter`) with exact sensor-to-display
 *    rotation, center-crop aspect ratio matching, optional horizontal mirroring,
 *    and instant privacy blanking — without opening a second camera session,
 *    without CPU bitmap copies, and without screen capture.
 */
class DualPreviewGlSurfaceProcessor(
    private val onSecondaryError: (String) -> Unit
) : SurfaceProcessor, SurfaceTexture.OnFrameAvailableListener {

    private val glThread = HandlerThread("FulookDualPreviewGL").apply { start() }
    private val glHandler = Handler(glThread.looper)
    val glExecutor: Executor = Executor { command ->
        if (!released.get()) {
            glHandler.post(command)
        }
    }

    private val released = AtomicBoolean(false)
    @Volatile
    private var hasAttachedSecondarySurface: Boolean = false

    // EGL / GLES state (accessed exclusively on glThread)
    private var eglDisplay: EGLDisplay = EGL14.EGL_NO_DISPLAY
    private var eglContext: EGLContext = EGL14.EGL_NO_CONTEXT
    private var eglConfig: EGLConfig? = null
    private var dummyPbuffer: EGLSurface = EGL14.EGL_NO_SURFACE
    private var programId: Int = 0
    private var oesTextureId: Int = 0
    private var aPositionLoc: Int = -1
    private var aTexCoordLoc: Int = -1
    private var uTexMatrixLoc: Int = -1

    private var inputTexture: SurfaceTexture? = null
    private var inputSurface: Surface? = null
    private var inputBufferWidth: Int = 1440
    private var inputBufferHeight: Int = 1080
    private var sensorOrientationDeg: Int = 90
    private var isFrontCamera: Boolean = false

    private var primaryOutput: SurfaceOutput? = null
    private var primarySurface: Surface? = null
    private var primaryEglSurface: EGLSurface = EGL14.EGL_NO_SURFACE

    private var secondarySurface: Surface? = null
    private var secondaryEglSurface: EGLSurface = EGL14.EGL_NO_SURFACE
    private var secondaryWidth: Int = 1
    private var secondaryHeight: Int = 1
    private var secondaryDisplayRotationDeg: Int = 0
    private var secondaryMirrored: Boolean = true
    private var secondaryPrivacyBlanked: Boolean = false

    private val texMatrix = FloatArray(16)
    private val primaryMatrix = FloatArray(16)
    private val secondaryUvMatrix = FloatArray(16)
    private val secondaryMatrix = FloatArray(16)

    private val quadVertices: FloatBuffer = ByteBuffer
        .allocateDirect(8 * 4)
        .order(ByteOrder.nativeOrder())
        .asFloatBuffer()
        .put(floatArrayOf(-1f, -1f, 1f, -1f, -1f, 1f, 1f, 1f))
        .apply { position(0) }

    private val quadTexCoords: FloatBuffer = ByteBuffer
        .allocateDirect(8 * 4)
        .order(ByteOrder.nativeOrder())
        .asFloatBuffer()
        .put(floatArrayOf(0f, 0f, 1f, 0f, 0f, 1f, 1f, 1f))
        .apply { position(0) }

    fun hasSecondarySurface(): Boolean = hasAttachedSecondarySurface && !released.get()

    fun updateCameraMetadata(sensorOrientationDegrees: Int, frontCamera: Boolean) {
        if (released.get()) return
        val normalized = ((sensorOrientationDegrees % 360) + 360) % 360
        glHandler.post {
            sensorOrientationDeg = normalized
            isFrontCamera = frontCamera
        }
    }

    override fun onInputSurface(request: SurfaceRequest) {
        if (released.get()) {
            request.willNotProvideSurface()
            return
        }
        glHandler.post {
            if (released.get()) {
                request.willNotProvideSurface()
                return@post
            }
            if (!ensureGlInitialized()) {
                request.willNotProvideSurface()
                return@post
            }
            releaseInputSurface()
            val resolution = request.resolution
            inputBufferWidth = resolution.width.coerceAtLeast(1)
            inputBufferHeight = resolution.height.coerceAtLeast(1)
            val st = SurfaceTexture(oesTextureId).apply {
                setDefaultBufferSize(inputBufferWidth, inputBufferHeight)
                setOnFrameAvailableListener(this@DualPreviewGlSurfaceProcessor, glHandler)
            }
            val surface = Surface(st)
            inputTexture = st
            inputSurface = surface
            request.provideSurface(surface, glExecutor) {
                glHandler.post {
                    if (inputSurface === surface) {
                        releaseInputSurface()
                    } else {
                        try {
                            surface.release()
                            st.release()
                        } catch (_: Exception) {}
                    }
                }
            }
        }
    }

    override fun onOutputSurface(surfaceOutput: SurfaceOutput) {
        if (released.get()) {
            surfaceOutput.close()
            return
        }
        glHandler.post {
            if (released.get()) {
                surfaceOutput.close()
                return@post
            }
            if (!ensureGlInitialized()) {
                surfaceOutput.close()
                return@post
            }
            releasePrimarySurface()
            primaryOutput = surfaceOutput
            val outSurface = surfaceOutput.getSurface(glExecutor) {
                glHandler.post {
                    if (primaryOutput === surfaceOutput) {
                        releasePrimarySurface()
                    }
                }
            }
            primarySurface = outSurface
            primaryEglSurface = createWindowSurfaceSafe(outSurface)
        }
    }

    fun setSecondarySurface(
        surface: Surface?,
        width: Int,
        height: Int,
        displayRotationDegrees: Int,
        mirrored: Boolean,
        privacyBlanked: Boolean
    ) {
        if (released.get()) return
        val normalizedRot = ((displayRotationDegrees % 360) + 360) % 360
        hasAttachedSecondarySurface = surface != null && surface.isValid
        glHandler.post {
            if (released.get()) return@post
            releaseSecondarySurface()
            secondaryMirrored = mirrored
            secondaryPrivacyBlanked = privacyBlanked
            secondaryWidth = width.coerceAtLeast(1)
            secondaryHeight = height.coerceAtLeast(1)
            secondaryDisplayRotationDeg = normalizedRot
            if (surface == null || !surface.isValid) {
                hasAttachedSecondarySurface = false
                return@post
            }
            if (!ensureGlInitialized()) {
                hasAttachedSecondarySurface = false
                onSecondaryError("EGL initialization failed")
                return@post
            }
            val eglSurf = createWindowSurfaceSafe(surface)
            if (eglSurf == EGL14.EGL_NO_SURFACE) {
                hasAttachedSecondarySurface = false
                onSecondaryError("Secondary EGLSurface creation failed")
                return@post
            }
            secondarySurface = surface
            secondaryEglSurface = eglSurf
            hasAttachedSecondarySurface = true
            if (secondaryPrivacyBlanked) {
                clearSecondarySurfaceDark()
            }
        }
    }

    fun updateSecondaryOptions(
        mirrored: Boolean? = null,
        privacyBlanked: Boolean? = null,
        width: Int? = null,
        height: Int? = null,
        displayRotationDegrees: Int? = null
    ) {
        if (released.get()) return
        glHandler.post {
            if (released.get()) return@post
            if (mirrored != null) secondaryMirrored = mirrored
            if (privacyBlanked != null) secondaryPrivacyBlanked = privacyBlanked
            if (width != null && width > 0) secondaryWidth = width
            if (height != null && height > 0) secondaryHeight = height
            if (displayRotationDegrees != null) {
                secondaryDisplayRotationDeg = ((displayRotationDegrees % 360) + 360) % 360
            }
            if (secondaryPrivacyBlanked) {
                clearSecondarySurfaceDark()
            }
        }
    }

    fun blankSecondarySurfaceNow() {
        if (released.get()) return
        glHandler.post {
            secondaryPrivacyBlanked = true
            clearSecondarySurfaceDark()
        }
    }

    fun detachSecondarySurface() {
        hasAttachedSecondarySurface = false
        if (released.get()) return
        glHandler.post {
            secondaryPrivacyBlanked = true
            clearSecondarySurfaceDark()
            releaseSecondarySurface()
        }
    }

    /**
     * Computes exact upright + center-crop + optional horizontal-mirror UV matrix
     * for the secondary outer display so the live preview is ALWAYS upright and
     * NEVER stretched regardless of sensor mount orientation, HAL texMatrix
     * rotation, or cover screen aspect ratio.
     */
    private fun computeSecondaryTextureMatrix(viewWidth: Int, viewHeight: Int) {
        // Detect whether Camera2/SurfaceTexture texMatrix already swaps U/V axes
        // (some OEM HALs bake 90°/270° into texMatrix directly).
        val texAlreadySwapped =
            kotlin.math.abs(texMatrix[1]) > 0.5f && kotlin.math.abs(texMatrix[4]) > 0.5f
        val rawRotCwDeg = if (isFrontCamera) {
            (sensorOrientationDeg + secondaryDisplayRotationDeg) % 360
        } else {
            (sensorOrientationDeg - secondaryDisplayRotationDeg + 360) % 360
        }
        val rotCwDeg = if (texAlreadySwapped) {
            // texMatrix already applied a 90°/270° axis swap; apply only residual rotation.
            ((rawRotCwDeg - 90) % 360 + 360) % 360
        } else {
            rawRotCwDeg
        }
        val totalAxisSwapped =
            (rawRotCwDeg == 90 || rawRotCwDeg == 270)
        val uprightBufW = (if (totalAxisSwapped) inputBufferHeight else inputBufferWidth).toFloat()
        val uprightBufH = (if (totalAxisSwapped) inputBufferWidth else inputBufferHeight).toFloat()
        val bufAspect = uprightBufW / uprightBufH.coerceAtLeast(1f)
        val viewAspect = viewWidth.toFloat() / viewHeight.toFloat().coerceAtLeast(1f)

        var scaleU = 1f
        var scaleV = 1f
        if (bufAspect > viewAspect) {
            scaleU = (viewAspect / bufAspect).coerceIn(0.1f, 1f)
        } else if (viewAspect > bufAspect) {
            scaleV = (bufAspect / viewAspect).coerceIn(0.1f, 1f)
        }

        // Front camera sensor image is already horizontally mirrored relative to rear;
        // XOR with requested mirror so outer display always matches requested mirroring.
        val effectiveMirror = if (isFrontCamera) !secondaryMirrored else secondaryMirrored
        val signedScaleU = if (effectiveMirror) -scaleU else scaleU

        // Applied right-to-left to aTexCoord:
        // 1. Center around (0.5, 0.5)
        // 2. Center-crop & mirror in upright outer-screen space
        // 3. Rotate UV by +rotCwDeg into buffer space
        // 4. Un-center back to [0, 1] and multiply by SurfaceTexture's OES texMatrix.
        Matrix.setIdentityM(secondaryUvMatrix, 0)
        Matrix.translateM(secondaryUvMatrix, 0, 0.5f, 0.5f, 0f)
        Matrix.rotateM(secondaryUvMatrix, 0, rotCwDeg.toFloat(), 0f, 0f, 1f)
        Matrix.scaleM(secondaryUvMatrix, 0, signedScaleU, scaleV, 1f)
        Matrix.translateM(secondaryUvMatrix, 0, -0.5f, -0.5f, 0f)

        Matrix.multiplyMM(secondaryMatrix, 0, texMatrix, 0, secondaryUvMatrix, 0)
    }

    override fun onFrameAvailable(surfaceTexture: SurfaceTexture) {
        if (released.get()) return
        try {
            if (eglDisplay == EGL14.EGL_NO_DISPLAY || eglContext == EGL14.EGL_NO_CONTEXT) return
            makeCurrentSafe(dummyPbuffer)
            surfaceTexture.updateTexImage()
            surfaceTexture.getTransformMatrix(texMatrix)
            val timestampNs = surfaceTexture.timestamp

            // 1. Primary PreviewView output (inner screen)
            val pOut = primaryOutput
            if (pOut != null && primaryEglSurface != EGL14.EGL_NO_SURFACE) {
                if (makeCurrentSafe(primaryEglSurface)) {
                    pOut.updateTransformMatrix(primaryMatrix, texMatrix)
                    val sz = pOut.size
                    GLES20.glViewport(0, 0, sz.width, sz.height)
                    drawOesQuad(primaryMatrix)
                    EGLExt.eglPresentationTimeANDROID(eglDisplay, primaryEglSurface, timestampNs)
                    EGL14.eglSwapBuffers(eglDisplay, primaryEglSurface)
                }
            }

            // 2. Optional secondary outer-display output (pure clean camera frame)
            if (secondaryEglSurface != EGL14.EGL_NO_SURFACE) {
                if (secondaryPrivacyBlanked) {
                    clearSecondarySurfaceDark()
                } else {
                    try {
                        if (makeCurrentSafe(secondaryEglSurface)) {
                            val dims = IntArray(2)
                            EGL14.eglQuerySurface(eglDisplay, secondaryEglSurface, EGL14.EGL_WIDTH, dims, 0)
                            EGL14.eglQuerySurface(eglDisplay, secondaryEglSurface, EGL14.EGL_HEIGHT, dims, 1)
                            val w = if (dims[0] > 0) dims[0] else secondaryWidth
                            val h = if (dims[1] > 0) dims[1] else secondaryHeight
                            // Use exact TextureView layout aspect if it differs from transient
                            // buffer query mid-resize so pixels stay 1:1 square.
                            val aspectW = if (secondaryWidth > 1 && secondaryHeight > 1) secondaryWidth else w
                            val aspectH = if (secondaryWidth > 1 && secondaryHeight > 1) secondaryHeight else h
                            GLES20.glViewport(0, 0, w, h)
                            computeSecondaryTextureMatrix(aspectW, aspectH)
                            drawOesQuad(secondaryMatrix)
                            EGLExt.eglPresentationTimeANDROID(
                                eglDisplay,
                                secondaryEglSurface,
                                timestampNs
                            )
                            if (!EGL14.eglSwapBuffers(eglDisplay, secondaryEglSurface)) {
                                releaseSecondarySurface()
                                onSecondaryError("Secondary display buffer swap failed")
                            }
                        }
                    } catch (e: Exception) {
                        releaseSecondarySurface()
                        onSecondaryError(e.message ?: "Secondary display draw error")
                    }
                }
            }
        } catch (_: Exception) {}
    }

    fun release() {
        hasAttachedSecondarySurface = false
        if (!released.compareAndSet(false, true)) return
        glHandler.post {
            releasePrimarySurface()
            releaseSecondarySurface()
            releaseInputSurface()
            releaseGlContext()
            glThread.quitSafely()
        }
    }

    private fun clearSecondarySurfaceDark() {
        if (secondaryEglSurface == EGL14.EGL_NO_SURFACE) return
        try {
            if (makeCurrentSafe(secondaryEglSurface)) {
                GLES20.glClearColor(0.067f, 0.075f, 0.071f, 1.0f) // #111312
                GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT)
                EGL14.eglSwapBuffers(eglDisplay, secondaryEglSurface)
            }
        } catch (_: Exception) {}
    }

    private fun drawOesQuad(matrix: FloatArray) {
        GLES20.glUseProgram(programId)
        GLES20.glActiveTexture(GLES20.GL_TEXTURE0)
        GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, oesTextureId)
        GLES20.glUniformMatrix4fv(uTexMatrixLoc, 1, false, matrix, 0)
        GLES20.glEnableVertexAttribArray(aPositionLoc)
        GLES20.glVertexAttribPointer(aPositionLoc, 2, GLES20.GL_FLOAT, false, 0, quadVertices)
        GLES20.glEnableVertexAttribArray(aTexCoordLoc)
        GLES20.glVertexAttribPointer(aTexCoordLoc, 2, GLES20.GL_FLOAT, false, 0, quadTexCoords)
        GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
        GLES20.glDisableVertexAttribArray(aPositionLoc)
        GLES20.glDisableVertexAttribArray(aTexCoordLoc)
        GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, 0)
    }

    private fun ensureGlInitialized(): Boolean {
        if (eglContext != EGL14.EGL_NO_CONTEXT) return true
        try {
            val display = EGL14.eglGetDisplay(EGL14.EGL_DEFAULT_DISPLAY)
            if (display == EGL14.EGL_NO_DISPLAY) return false
            val version = IntArray(2)
            if (!EGL14.eglInitialize(display, version, 0, version, 1)) return false
            val attribs = intArrayOf(
                EGL14.EGL_RED_SIZE, 8,
                EGL14.EGL_GREEN_SIZE, 8,
                EGL14.EGL_BLUE_SIZE, 8,
                EGL14.EGL_ALPHA_SIZE, 8,
                EGL14.EGL_RENDERABLE_TYPE, EGL14.EGL_OPENGL_ES2_BIT,
                EGL14.EGL_SURFACE_TYPE, EGL14.EGL_WINDOW_BIT or EGL14.EGL_PBUFFER_BIT,
                EGL14.EGL_NONE
            )
            val configs = arrayOfNulls<EGLConfig>(1)
            val numConfigs = IntArray(1)
            if (!EGL14.eglChooseConfig(display, attribs, 0, configs, 0, 1, numConfigs, 0) ||
                configs[0] == null
            ) {
                return false
            }
            val cfg = configs[0]!!
            val ctxAttribs = intArrayOf(EGL14.EGL_CONTEXT_CLIENT_VERSION, 2, EGL14.EGL_NONE)
            val ctx = EGL14.eglCreateContext(display, cfg, EGL14.EGL_NO_CONTEXT, ctxAttribs, 0)
            if (ctx == EGL14.EGL_NO_CONTEXT) return false
            val pbufAttribs = intArrayOf(
                EGL14.EGL_WIDTH, 1,
                EGL14.EGL_HEIGHT, 1,
                EGL14.EGL_NONE
            )
            val pbuf = EGL14.eglCreatePbufferSurface(display, cfg, pbufAttribs, 0)
            if (pbuf == EGL14.EGL_NO_SURFACE) return false
            if (!EGL14.eglMakeCurrent(display, pbuf, pbuf, ctx)) return false

            eglDisplay = display
            eglConfig = cfg
            eglContext = ctx
            dummyPbuffer = pbuf

            programId = buildOesProgram()
            if (programId == 0) return false
            aPositionLoc = GLES20.glGetAttribLocation(programId, "aPosition")
            aTexCoordLoc = GLES20.glGetAttribLocation(programId, "aTexCoord")
            uTexMatrixLoc = GLES20.glGetUniformLocation(programId, "uTexMatrix")

            val textures = IntArray(1)
            GLES20.glGenTextures(1, textures, 0)
            oesTextureId = textures[0]
            GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, oesTextureId)
            GLES20.glTexParameteri(
                GLES11Ext.GL_TEXTURE_EXTERNAL_OES,
                GLES20.GL_TEXTURE_MIN_FILTER,
                GLES20.GL_LINEAR
            )
            GLES20.glTexParameteri(
                GLES11Ext.GL_TEXTURE_EXTERNAL_OES,
                GLES20.GL_TEXTURE_MAG_FILTER,
                GLES20.GL_LINEAR
            )
            GLES20.glTexParameteri(
                GLES11Ext.GL_TEXTURE_EXTERNAL_OES,
                GLES20.GL_TEXTURE_WRAP_S,
                GLES20.GL_CLAMP_TO_EDGE
            )
            GLES20.glTexParameteri(
                GLES11Ext.GL_TEXTURE_EXTERNAL_OES,
                GLES20.GL_TEXTURE_WRAP_T,
                GLES20.GL_CLAMP_TO_EDGE
            )
            GLES20.glBindTexture(GLES11Ext.GL_TEXTURE_EXTERNAL_OES, 0)
            return true
        } catch (_: Exception) {
            releaseGlContext()
            return false
        }
    }

    private fun createWindowSurfaceSafe(surface: Surface): EGLSurface {
        val cfg = eglConfig ?: return EGL14.EGL_NO_SURFACE
        if (eglDisplay == EGL14.EGL_NO_DISPLAY || !surface.isValid) {
            return EGL14.EGL_NO_SURFACE
        }
        return try {
            EGL14.eglCreateWindowSurface(
                eglDisplay,
                cfg,
                surface,
                intArrayOf(EGL14.EGL_NONE),
                0
            )
        } catch (_: Exception) {
            EGL14.EGL_NO_SURFACE
        }
    }

    private fun makeCurrentSafe(surface: EGLSurface): Boolean {
        if (eglDisplay == EGL14.EGL_NO_DISPLAY ||
            eglContext == EGL14.EGL_NO_CONTEXT ||
            surface == EGL14.EGL_NO_SURFACE
        ) {
            return false
        }
        return EGL14.eglMakeCurrent(eglDisplay, surface, surface, eglContext)
    }

    private fun releaseInputSurface() {
        try {
            inputTexture?.setOnFrameAvailableListener(null)
        } catch (_: Exception) {}
        try {
            inputSurface?.release()
        } catch (_: Exception) {}
        try {
            inputTexture?.release()
        } catch (_: Exception) {}
        inputSurface = null
        inputTexture = null
    }

    private fun releasePrimarySurface() {
        if (primaryEglSurface != EGL14.EGL_NO_SURFACE && eglDisplay != EGL14.EGL_NO_DISPLAY) {
            makeCurrentSafe(dummyPbuffer)
            try {
                EGL14.eglDestroySurface(eglDisplay, primaryEglSurface)
            } catch (_: Exception) {}
        }
        primaryEglSurface = EGL14.EGL_NO_SURFACE
        primarySurface = null
        try {
            primaryOutput?.close()
        } catch (_: Exception) {}
        primaryOutput = null
    }

    private fun releaseSecondarySurface() {
        hasAttachedSecondarySurface = false
        if (secondaryEglSurface != EGL14.EGL_NO_SURFACE && eglDisplay != EGL14.EGL_NO_DISPLAY) {
            makeCurrentSafe(dummyPbuffer)
            try {
                EGL14.eglDestroySurface(eglDisplay, secondaryEglSurface)
            } catch (_: Exception) {}
        }
        secondaryEglSurface = EGL14.EGL_NO_SURFACE
        secondarySurface = null
    }

    private fun releaseGlContext() {
        if (eglDisplay != EGL14.EGL_NO_DISPLAY) {
            try {
                EGL14.eglMakeCurrent(
                    eglDisplay,
                    EGL14.EGL_NO_SURFACE,
                    EGL14.EGL_NO_SURFACE,
                    EGL14.EGL_NO_CONTEXT
                )
            } catch (_: Exception) {}
            if (dummyPbuffer != EGL14.EGL_NO_SURFACE) {
                try {
                    EGL14.eglDestroySurface(eglDisplay, dummyPbuffer)
                } catch (_: Exception) {}
            }
            if (eglContext != EGL14.EGL_NO_CONTEXT) {
                try {
                    EGL14.eglDestroyContext(eglDisplay, eglContext)
                } catch (_: Exception) {}
            }
            try {
                EGL14.eglTerminate(eglDisplay)
            } catch (_: Exception) {}
        }
        dummyPbuffer = EGL14.EGL_NO_SURFACE
        eglContext = EGL14.EGL_NO_CONTEXT
        eglDisplay = EGL14.EGL_NO_DISPLAY
        eglConfig = null
        programId = 0
        oesTextureId = 0
    }

    private fun buildOesProgram(): Int {
        val vsSrc = """
            attribute vec4 aPosition;
            attribute vec4 aTexCoord;
            uniform mat4 uTexMatrix;
            varying vec2 vTexCoord;
            void main() {
                gl_Position = aPosition;
                vTexCoord = (uTexMatrix * aTexCoord).xy;
            }
        """.trimIndent()
        val fsSrc = """
            #extension GL_OES_EGL_image_external : require
            precision mediump float;
            varying vec2 vTexCoord;
            uniform samplerExternalOES sTexture;
            void main() {
                gl_FragColor = texture2D(sTexture, vTexCoord);
            }
        """.trimIndent()
        val vs = compileShader(GLES20.GL_VERTEX_SHADER, vsSrc)
        val fs = compileShader(GLES20.GL_FRAGMENT_SHADER, fsSrc)
        if (vs == 0 || fs == 0) return 0
        val prog = GLES20.glCreateProgram()
        GLES20.glAttachShader(prog, vs)
        GLES20.glAttachShader(prog, fs)
        GLES20.glLinkProgram(prog)
        val linked = IntArray(1)
        GLES20.glGetProgramiv(prog, GLES20.GL_LINK_STATUS, linked, 0)
        GLES20.glDeleteShader(vs)
        GLES20.glDeleteShader(fs)
        if (linked[0] == 0) {
            GLES20.glDeleteProgram(prog)
            return 0
        }
        return prog
    }

    private fun compileShader(type: Int, src: String): Int {
        val shader = GLES20.glCreateShader(type)
        GLES20.glShaderSource(shader, src)
        GLES20.glCompileShader(shader)
        val compiled = IntArray(1)
        GLES20.glGetShaderiv(shader, GLES20.GL_COMPILE_STATUS, compiled, 0)
        if (compiled[0] == 0) {
            GLES20.glDeleteShader(shader)
            return 0
        }
        return shader
    }
}
