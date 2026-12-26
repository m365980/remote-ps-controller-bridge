package com.psbridge.ps_bridge_app

import android.view.KeyEvent
import android.view.MotionEvent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    private var controllerPlugin: PsControllerPlugin? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        controllerPlugin = PsControllerPlugin(this, flutterEngine.dartExecutor.binaryMessenger)
    }

    override fun dispatchKeyEvent(event: KeyEvent): Boolean {
        if (controllerPlugin?.handleKeyEvent(event) == true) return true
        return super.dispatchKeyEvent(event)
    }

    override fun dispatchGenericMotionEvent(event: MotionEvent): Boolean {
        if (controllerPlugin?.handleMotionEvent(event) == true) return true
        return super.dispatchGenericMotionEvent(event)
    }

    override fun onDestroy() {
        controllerPlugin?.dispose()
        controllerPlugin = null
        super.onDestroy()
    }
}
