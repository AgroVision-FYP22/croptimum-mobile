package org.croptimum.croptimum_mobile

/** The limits of `ImageLimits` in `croptimum_local_ai`, which refuses larger photos. */
internal object PhotoLimits {
    const val MAX_BYTES = 5 * 1024 * 1024
    private const val MAX_PIXELS = 20_000_000L

    /** Twice the side a photo is decoded to for the model, so no detail it uses is lost. */
    private const val RESIZED_SIDE = 2048

    fun tooManyPixels(width: Int, height: Int) = width.toLong() * height > MAX_PIXELS

    /** The size with the same shape whose longer side is at most [RESIZED_SIDE]. */
    fun fit(width: Int, height: Int): Pair<Int, Int> {
        val longer = maxOf(width, height)
        if (longer <= RESIZED_SIDE) return width to height
        fun scaled(side: Int) = maxOf(1, (side.toLong() * RESIZED_SIDE / longer).toInt())
        return scaled(width) to scaled(height)
    }
}
