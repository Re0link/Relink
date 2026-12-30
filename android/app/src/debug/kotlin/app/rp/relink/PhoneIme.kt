package app.rp.relink

internal class PhoneIme(private val setPolicy: (Int) -> Unit) {
    private var applied: Int? = null

    // Only ownership changes need a WindowManager call. MOVE and tree reads never enter here.
    @Synchronized fun manual(enabled: Boolean) {
        val policy = if (enabled) LOCAL else HIDE
        if (applied == policy) return
        setPolicy(policy)
        applied = policy
    }

    companion object {
        const val LOCAL = 0
        const val HIDE = 2
    }
}
