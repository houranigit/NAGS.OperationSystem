package com.nags.operations.flutter

/** Main-thread ownership of the Flutter engine allowed to use account data. */
internal class OperationsEngineArbiter<Engine : Any> {
    private val waiting = linkedMapOf<Engine, MutableList<(Boolean) -> Unit>>()

    var foreground: Engine? = null
        private set
    private var headless = false

    fun claimForeground(engine: Engine, reply: (Boolean) -> Unit) {
        if (foreground === engine) {
            reply(true)
            return
        }
        waiting.getOrPut(engine) { mutableListOf() }.add(reply)
        promoteForeground()
    }

    fun detachForeground(engine: Engine) {
        waiting.remove(engine)?.forEach { it(false) }
    }

    fun expireForegroundClaim(engine: Engine, reply: (Boolean) -> Unit) {
        val claims = waiting[engine] ?: return
        if (!claims.remove(reply)) return
        if (claims.isEmpty()) waiting.remove(engine)
        reply(false)
    }

    fun foregroundDestroyed(engine: Engine) {
        detachForeground(engine)
        if (foreground === engine) {
            foreground = null
            promoteForeground()
        }
    }

    fun claimHeadless(): Boolean {
        if (headless || foreground != null) return false
        headless = true
        return true
    }

    fun headlessDestroyed() {
        check(headless)
        headless = false
        promoteForeground()
    }

    private fun promoteForeground() {
        if (headless || foreground != null) return
        val next = waiting.entries.firstOrNull() ?: return
        foreground = next.key
        waiting.remove(next.key)
        next.value.forEach { it(true) }
    }
}
