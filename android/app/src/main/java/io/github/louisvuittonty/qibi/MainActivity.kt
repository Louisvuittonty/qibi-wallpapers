package io.github.louisvuittonty.qibi

import android.os.Build
import android.os.Bundle
import android.view.WindowManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.enableEdgeToEdge
import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.lifecycleScope
import io.github.louisvuittonty.qibi.core.QibiRepository
import io.github.louisvuittonty.qibi.ui.QibiApp
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.collect
import kotlinx.coroutines.launch

/** Retains the application-context repository and its one restore across rotation. */
private class RepositoryOwner(val repository: QibiRepository) : ViewModel() {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    init { scope.launch { repository.restore() } }
    override fun onCleared() { scope.cancel() }
}

class MainActivity : ComponentActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        enableEdgeToEdge()
        val owner = ViewModelProvider(this, object : ViewModelProvider.Factory {
            @Suppress("UNCHECKED_CAST")
            override fun <T : ViewModel> create(modelClass: Class<T>): T =
                RepositoryOwner(QibiRepository(applicationContext)) as T
        })[RepositoryOwner::class.java]
        lifecycleScope.launch {
            owner.repository.access.collect { access ->
                if (access.sensitiveEnabled) window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                else window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                if (Build.VERSION.SDK_INT >= 33) setRecentsScreenshotEnabled(!access.sensitiveEnabled)
            }
        }
        setContent { QibiApp(owner.repository) }
    }
}
