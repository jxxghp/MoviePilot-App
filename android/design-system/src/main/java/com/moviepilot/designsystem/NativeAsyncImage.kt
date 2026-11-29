package com.moviepilot.designsystem

import android.graphics.drawable.Animatable
import android.graphics.drawable.Drawable
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.ColorFilter
import androidx.compose.ui.graphics.painter.Painter
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.compose.LocalLifecycleOwner
import coil.compose.AsyncImage
import coil.compose.AsyncImagePainter

/** 统一网络图片入口：复用 Coil 请求，在离屏、页面退出或应用后台时暂停动图。 */
@Composable
fun NativeAsyncImage(
    model: Any?,
    contentDescription: String?,
    modifier: Modifier = Modifier,
    placeholder: Painter? = null,
    error: Painter? = null,
    fallback: Painter? = error,
    onLoading: ((AsyncImagePainter.State.Loading) -> Unit)? = null,
    onSuccess: ((AsyncImagePainter.State.Success) -> Unit)? = null,
    onError: ((AsyncImagePainter.State.Error) -> Unit)? = null,
    alignment: Alignment = Alignment.Center,
    contentScale: ContentScale = ContentScale.Fit,
    alpha: Float = 1f,
    colorFilter: ColorFilter? = null,
) {
    var drawable by remember(model) { mutableStateOf<Drawable?>(null) }
    var visible by remember(model) { mutableStateOf(false) }
    val lifecycleState by LocalLifecycleOwner.current.lifecycle.currentStateFlow.collectAsState()
    val playing = visible && lifecycleState.isAtLeast(Lifecycle.State.RESUMED)
    DisposableEffect(drawable, playing) {
        val animation = drawable as? Animatable
        if (playing) animation?.start() else animation?.stop()
        onDispose { animation?.stop() }
    }
    AsyncImage(
        model = model,
        contentDescription = contentDescription,
        modifier = modifier.onGloballyPositioned { coordinates ->
            val bounds = coordinates.boundsInWindow()
            visible = coordinates.isAttached && bounds.width > 0f && bounds.height > 0f
        },
        placeholder = placeholder,
        error = error,
        fallback = fallback,
        onLoading = { drawable = null; onLoading?.invoke(it) },
        onSuccess = { drawable = it.result.drawable; onSuccess?.invoke(it) },
        onError = { drawable = null; onError?.invoke(it) },
        alignment = alignment,
        contentScale = contentScale,
        alpha = alpha,
        colorFilter = colorFilter,
    )
}
