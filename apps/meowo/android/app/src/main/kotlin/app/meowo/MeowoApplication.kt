package app.meowo

import android.app.Application
import io.flutter.embedding.engine.FlutterEngine

/// Owns the single FlutterEngine (and therefore the single Dart isolate and
/// native workspace handle/flock) for this app process.
///
/// FlutterActivity is destroyed when the user backs out of the library, but
/// the engine must survive so a same-process relaunch reattaches to the same
/// writable workspace instead of opening a second handle and falling into
/// read-only mode. A real second process still contends on the native flock.
class MeowoApplication : Application() {
    private var cachedFlutterEngine: FlutterEngine? = null

    @Synchronized
    fun getOrCreateFlutterEngine(): FlutterEngine {
        cachedFlutterEngine?.let { return it }
        // FlutterEngine(context) registers the generated plugins automatically.
        // Dart is started by the first FlutterActivity attach (the host-provided
        // engine is not marked as a cachedEngineId, so the delegate runs main()).
        val engine = FlutterEngine(this)
        cachedFlutterEngine = engine
        return engine
    }
}
