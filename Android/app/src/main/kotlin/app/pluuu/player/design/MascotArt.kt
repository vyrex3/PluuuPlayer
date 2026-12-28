package app.pluuu.player.design

import android.graphics.Canvas
import android.graphics.DiscretePathEffect
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PathEffect
import android.graphics.RectF
import android.graphics.Shader
import androidx.core.graphics.PathParser
import androidx.core.graphics.withSave
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

/** Haltung der Figur in einem Augenblick. Längen in Punkten der Zeichnung (1024 × 1024), Winkel in Grad. */
internal class Pose {
    var x = 0f
    var y = 0f
    var angle = 0f
    var scaleX = 1f
    var scaleY = 1f
    var leaf = 0f
    var sway = 0f
    var lookX = 0f
    var lookY = 0f
    /** 0: offen, 1: zu. */
    var blink = 0f
    /** Der Schnabel geht beim Reden auf und zu. */
    var talk = 0f
    var isAsleep = false
}

/**
 * Zeichnet Pluuu aus einzelnen Teilen, damit sich Augen, Blatt und Kleidung bewegen können. Dieselben Formen wie in
 * MascotArt.swift und MascotArt.cs.
 */
internal class MascotArt {
    private val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
        strokeJoin = Paint.Join.ROUND
        strokeCap = Paint.Cap.ROUND
    }
    private val path = Path()
    private val area = RectF()
    private val wobble: PathEffect = DiscretePathEffect(28f, 6.5f)

    // Werkzeuge

    private fun fill(canvas: Canvas, path: Path, color: Int) {
        paint.style = Paint.Style.FILL
        paint.color = color
        canvas.drawPath(path, paint)
    }

    private fun line(canvas: Canvas, path: Path, color: Int, width: Float) {
        paint.style = Paint.Style.STROKE
        paint.color = color
        paint.strokeWidth = width
        canvas.drawPath(path, paint)
    }

    /** Gefüllte Form mit Kontur. */
    private fun shape(canvas: Canvas, path: Path, color: Int, width: Float = 24f) {
        fill(canvas, path, color)
        line(canvas, path, INK, width)
    }

    private fun fill(canvas: Canvas, data: String, color: Int) = fill(canvas, svg(data), color)
    private fun line(canvas: Canvas, data: String, color: Int, width: Float) = line(canvas, svg(data), color, width)
    private fun shape(canvas: Canvas, data: String, color: Int, width: Float = 24f) = shape(canvas, svg(data), color, width)

    private fun oval(canvas: Canvas, x: Float, y: Float, width: Float, height: Float, color: Int, line: Float = 0f) {
        path.rewind()
        area.set(x - width, y - height, x + width, y + height)
        path.addOval(area, Path.Direction.CW)
        if (line > 0) shape(canvas, path, color, line) else fill(canvas, path, color)
    }

    private fun box(canvas: Canvas, left: Float, top: Float, right: Float, bottom: Float, radius: Float, color: Int, line: Float = 0f) {
        path.rewind()
        path.addRoundRect(left, top, right, bottom, radius, radius, Path.Direction.CW)
        if (line > 0) shape(canvas, path, color, line) else fill(canvas, path, color)
    }

    private inline fun turned(canvas: Canvas, x: Float, y: Float, angle: Float, scale: Float = 1f, draw: () -> Unit) = canvas.withSave {
        translate(x, y)
        rotate(angle)
        if (scale != 1f) scale(scale, scale)
        draw()
    }

    private inline fun rotated(canvas: Canvas, angle: Float, x: Float, y: Float, draw: () -> Unit) = canvas.withSave {
        rotate(angle, x, y)
        draw()
    }

    // Figur

    /** Zeichnet in ein Quadrat von [SIDE] Punkten. Beim Hüpfen ragt die Figur darüber hinaus. */
    fun draw(canvas: Canvas, outfit: Outfit, pose: Pose) = canvas.withSave {
        val room = outfit.headroom
        if (room > 0) {
            val scale = SIDE / (SIDE + room)
            translate((SIDE - SIDE * scale) / 2, room * scale)
            scale(scale, scale)
        }
        // Je höher die Figur springt, desto kleiner und heller wird ihr Schatten.
        val height = (-pose.y / 320).coerceIn(0f, 1f)
        oval(this, 512 + pose.x, 930f, 250 * (1 - height * 0.45f), 26 * (1 - height * 0.4f), 0.alpha(0.22f * (1 - height * 0.6f)))
        translate(pose.x, pose.y)
        rotate(pose.angle, FOOT_X, FOOT_Y)
        scale(pose.scaleX, pose.scaleY, FOOT_X, FOOT_Y)

        val pencil = if (outfit.skin == Skin.Sketch) wobble else null
        paint.pathEffect = pencil
        if (outfit.extra == Extra.Wings) drawWings(this, pose)
        drawLeaf(this, outfit, pose)
        drawBody(this, outfit)
        if (outfit.extra == Extra.Scarf) drawScarf(this, pose)
        drawFace(this, outfit, pose)
        paint.pathEffect = null
        drawGlasses(this, outfit.glasses)
        drawHead(this, outfit.head, pose)
        paint.pathEffect = pencil
        drawExtra(this, outfit.extra, pose)
        paint.pathEffect = null
    }

    private fun drawLeaf(canvas: Canvas, outfit: Outfit, pose: Pose) {
        rotated(canvas, pose.leaf, 556f, 187f) {
            shape(canvas, LEAF, solid(outfit.leaf), 30f)
            line(canvas, "M566 188 L762 146", INK, 14f)
        }
        rotated(canvas, pose.leaf * 0.3f, 513f, 250f) {
            line(canvas, STEM, INK, 58f)
            line(canvas, STEM, solid(if (outfit.skin == Skin.Ink) 0x4B4B4B else 0x8A5A2B), 26f)
        }
    }

    private fun drawBody(canvas: Canvas, outfit: Outfit) {
        fill(canvas, BODY, solid(outfit.body))
        val effect = paint.pathEffect
        paint.pathEffect = null
        canvas.withSave { drawSkin(this, outfit) }
        paint.pathEffect = effect
        if (outfit.skin == Skin.Sketch) for (data in listOf("M180 670 L265 780", "M225 655 L330 785", "M275 650 L375 775", "M715 770 L800 670", "M665 790 L775 690")) line(canvas, data, INK, 9f)
        line(canvas, BODY, INK, 30f)
        if (outfit.skin == Skin.Ink) shape(canvas, "M858 230 C 888 280 892 300 892 318 C 892 361 826 361 826 318 C 826 300 834 270 858 230 Z", WHITE, 16f)
    }

    /** Alles, was auf dem Körper liegt und nicht über seinen Rand ragt. */
    private fun drawSkin(canvas: Canvas, outfit: Outfit) {
        canvas.clipPath(svg(BODY))
        val light = solid(outfit.light)
        if (outfit.skin != Skin.Shine) fill(canvas, BODY_SHADE, solid(outfit.dark))
        when (outfit.skin) {
            Skin.Sprinkles -> for ((x, y, angle, color) in SPRINKLES) turned(canvas, x.toFloat(), y.toFloat(), angle.toFloat()) { line(canvas, "M-20 0 L20 0", solid(color), 22f) }
            Skin.Dots -> for (row in 0..6) for (column in 0..6) oval(canvas, 170f + column * 120 + row % 2 * 60, 290f + row * 100, 24f, 24f, light.alpha(0.6f))
            Skin.Stripes -> for (x in -500 until 1100 step 150) line(canvas, "M$x 940 L${x + 720} 220", light.alpha(0.43f), 52f)
            Skin.Shine -> {
                paint.shader = LinearGradient(
                    250f, 250f, 760f, 900f, intArrayOf(light.alpha(0.5f), outfit.body.alpha(0f), solid(outfit.dark)), floatArrayOf(0f, 0.4f, 1f), Shader.TileMode.CLAMP,
                )
                fill(canvas, BODY, WHITE)
                paint.shader = null
                line(canvas, "M735 345 C 795 400 815 450 818 515", WHITE.alpha(0.85f), 22f)
            }
            Skin.Plain, Skin.Ink, Skin.Sketch -> Unit
        }
        if (outfit.skin != Skin.Sketch) fill(canvas, BODY_LIGHT, light)
    }

    private fun drawFace(canvas: Canvas, outfit: Outfit, pose: Pose) {
        oval(canvas, 270f, 622f, 50f, 30f, solid(outfit.cheek))
        oval(canvas, 754f, 622f, 50f, 30f, solid(outfit.cheek))
        if (outfit.skin == Skin.Ink) for (data in listOf("M250 592 L292 652", "M212 602 L250 658", "M770 592 L732 652", "M808 602 L770 658")) line(canvas, data, INK, 16f)
        drawEye(canvas, outfit, pose, 372f, 1)
        drawEye(canvas, outfit, pose, 652f, -1)
        if (outfit.extra == Extra.Wings) {
            shape(canvas, "M462 812 L512 800 L494 868 Z", WHITE, 14f)
            shape(canvas, "M556 780 L604 758 L592 822 Z", WHITE, 14f)
        }
        canvas.withSave {
            scale(1 + pose.talk * 0.08f, 1 + pose.talk * 0.2f, 530f, 714f)
            shape(this, BEAK, solid(outfit.beak), 28f)
            box(this, 468f, 644f, 484f, 724f, 8f, WHITE.alpha(0.6f))
        }
    }

    /** [side] 1: linkes Auge, -1: rechtes. Die Pupillen schauen leicht zur Mitte. */
    private fun drawEye(canvas: Canvas, outfit: Outfit, pose: Pose, x: Float, side: Int) {
        val y = 470f
        fun arc(width: Float, start: Float, bend: Float, thickness: Float) {
            path.rewind()
            path.moveTo(x - width, y + start)
            path.quadTo(x, y + start + bend, x + width, y + start)
            line(canvas, path, INK, thickness)
        }
        // Schlafend hängt der Bogen nach unten, fröhlich zeigt er nach oben.
        if (pose.isAsleep) return arc(78f, 14f, 98f, 30f)
        if (outfit.eyes == EyeKind.Happy) return arc(78f, 14f, -119f, 30f)
        val open = 1 - pose.blink.coerceIn(0f, 1f)
        if (open < 0.12f) return arc(88f, 6f, 28f, 28f)
        canvas.withSave {
            scale(1f, open, x, y)
            oval(this, x, y, 96f, 112f, solid(outfit.eyeWhite), 24f)
            withSave {
                path.rewind()
                area.set(x - 84, y - 100, x + 84, y + 100)
                path.addOval(area, Path.Direction.CW)
                clipPath(path)
                val (px, py) = x + side * 22 + pose.lookX * 27 to y + 16 + pose.lookY * 32
                when (outfit.eyes) {
                    EyeKind.Hearts -> turned(this, px, py, 0f, 1.5f) { fill(canvas, HEART, solid(0xFF3D7F)) }
                    EyeKind.Cat -> {
                        oval(this, px, py - 6, 66f, 78f, solid(0x9BE15D))
                        oval(this, px, py - 6, 17f, 64f, INK)
                        oval(this, px + 18, py - 34, 15f, 15f, WHITE)
                    }
                    else -> {
                        oval(this, px, py, 48f, 60f, INK)
                        if (outfit.eyes == EyeKind.Stars) turned(this, px + 6, py - 6, 0f, 0.92f) { fill(canvas, star, WHITE) } else oval(this, px + 18, py - 26, 19f, 19f, WHITE)
                    }
                }
                if (outfit.eyes == EyeKind.Sleepy) {
                    // Das Lid hat die Farbe des Körpers.
                    paint.style = Paint.Style.FILL
                    paint.color = solid(outfit.body)
                    drawRect(x - 100, y - 120, x + 100, y - 8, paint)
                    line(this, if (side > 0) "M276 462 L468 462" else "M556 462 L748 462", INK, 20f)
                }
            }
            if (outfit.eyes == EyeKind.Sleepy) {
                path.rewind()
                area.set(x - 96, y - 112, x + 96, y + 112)
                path.addOval(area, Path.Direction.CW)
                line(this, path, INK, 24f)
            }
        }
    }

    // Kleidung

    private fun drawWings(canvas: Canvas, pose: Pose) {
        val (flap, color) = pose.sway * 14 to solid(0x3F2560)
        rotated(canvas, flap, 230f, 480f) {
            shape(canvas, "M230 380 C 150 420 80 380 44 306 C 20 420 30 520 78 640 C 96 590 118 590 140 620 C 160 580 190 580 230 620 Z", color, 22f)
        }
        rotated(canvas, -flap, 794f, 480f) {
            shape(canvas, "M794 380 C 874 420 944 380 980 306 C 1004 420 994 520 946 640 C 928 590 906 590 884 620 C 864 580 834 580 794 620 Z", color, 22f)
        }
    }

    private fun drawScarf(canvas: Canvas, pose: Pose) {
        val red = solid(0xE5383B)
        rotated(canvas, pose.sway * 9, 330f, 850f) {
            shape(canvas, "M280 830 L372 850 L352 1000 L252 976 Z", red)
            line(canvas, "M268 920 L362 942", WHITE, 22f)
        }
        shape(canvas, "M196 742 C 300 850 420 868 512 868 C 620 866 744 832 828 736 L 850 800 C 770 900 640 944 512 944 C 380 944 260 900 176 806 Z", red)
        for (data in listOf("M300 846 L282 898", "M420 880 L412 930", "M590 878 L600 930", "M730 832 L756 880")) line(canvas, data, WHITE, 22f)
    }

    private fun drawGlasses(canvas: Canvas, glasses: Eyewear) {
        val cyan = solid(0x2DE2FF)
        when (glasses) {
            Eyewear.None -> Unit
            Eyewear.Cinema -> {
                shape(canvas, "M226 384 L822 384 L816 600 L600 600 C 570 600 552 520 516 510 C 480 520 462 600 432 600 L232 600 Z", WHITE)
                box(canvas, 262f, 420f, 440f, 560f, 6f, solid(0xFF4455), 18f)
                box(canvas, 590f, 420f, 784f, 560f, 6f, solid(0x36B0FF), 18f)
            }
            Eyewear.Visor -> {
                shape(canvas, "M156 398 L868 372 L880 528 L610 548 L556 506 L470 506 L420 556 L172 538 Z", solid(0xFCEE0A))
                shape(canvas, "M214 440 L822 420 L828 484 L590 500 L560 470 L464 470 L418 510 L222 498 Z", solid(0x171A2C), 12f)
                for (data in listOf("M250 470 L456 466 L486 446 L540 446 L570 464 L796 456", "M640 330 L712 262 L786 262", "M196 860 L280 860 L330 806")) line(canvas, data, cyan, 14f)
            }
            Eyewear.Pixel -> {
                shape(canvas, PIXEL_GLASSES, solid(0x0B0714), 40f)
                line(canvas, PIXEL_GLASSES, cyan, 14f)
                for (x in listOf(270, 590)) fill(canvas, "M$x 440 h64 v64 h-32 v-32 h-32 Z", WHITE)
            }
            Eyewear.Hearts -> {
                line(canvas, "M470 440 C 500 420 524 420 554 440", INK, 26f)
                for (x in listOf(366f, 658f)) turned(canvas, x, 478f, 0f, 3.1f) {
                    fill(canvas, HEART, 0xFF4F9A.alpha(0.8f))
                    line(canvas, HEART, INK, 9f)
                    line(canvas, "M-26 -22 C -34 -14 -34 -4 -28 6", WHITE.alpha(0.82f), 6f)
                }
            }
            Eyewear.Round -> {
                line(canvas, "M492 460 C 504 446 520 446 532 460", INK, 26f)
                for (x in listOf(372f, 652f)) {
                    oval(canvas, x, 472f, 128f, 128f, WHITE.alpha(0.16f))
                    line(canvas, path, INK, 34f)
                    line(canvas, path, solid(0xFFC233), 14f)
                }
            }
        }
    }

    private fun drawHead(canvas: Canvas, head: Headwear, pose: Pose) {
        val gold = solid(0xFFC928)
        when (head) {
            Headwear.None -> Unit
            Headwear.Headband -> {
                val red = solid(0xE8202E)
                rotated(canvas, pose.sway * 8, 850f, 380f) {
                    shape(canvas, "M846 372 L962 268 L934 356 Z", red, 20f)
                    shape(canvas, "M846 384 L956 384 L900 438 Z", red, 20f)
                }
                shape(canvas, "M190 344 C 300 268 420 262 512 268 C 620 262 750 280 838 356 L 862 420 C 760 352 640 336 512 338 C 390 336 268 352 168 424 Z", red, 22f)
                box(canvas, 430f, 268f, 590f, 352f, 10f, solid(0xD5DEE8), 20f)
                line(canvas, "M510 286 L510 334 M478 310 L542 310", INK, 14f)
            }
            Headwear.Headphones -> {
                val blue = solid(0x4C9BFF)
                line(canvas, "M142 470 C 142 70 892 70 892 470", INK, 58f)
                line(canvas, "M142 470 C 142 70 892 70 892 470", blue, 28f)
                box(canvas, 88f, 430f, 198f, 640f, 46f, blue, 24f)
                box(canvas, 836f, 430f, 946f, 640f, 46f, blue, 24f)
            }
            Headwear.Crown -> turned(canvas, 400f, 262f, -14f) {
                shape(canvas, "M-150 40 L-172 -112 L-84 -44 L0 -150 L84 -44 L172 -112 L150 40 C 60 62 -60 62 -150 40 Z", gold)
                line(canvas, "M-134 12 C -50 32 50 32 134 12", solid(0xE09A12), 14f)
                oval(canvas, 0f, -30f, 24f, 24f, solid(0xFF3D7F), 12f)
                for ((x, y, size) in listOf(Triple(-172f, -118f, 20f), Triple(172f, -118f, 20f), Triple(0f, -158f, 22f))) oval(canvas, x, y, size, size, solid(0x36D6FF), 12f)
            }
            Headwear.PartyHat -> turned(canvas, 400f, 272f, -14f) {
                shape(canvas, "M-138 24 L0 -300 L138 24 C 60 52 -60 52 -138 24 Z", solid(0xFF5FA2))
                canvas.withSave {
                    clipPath(svg("M-126 20 L0 -276 L126 20 C 60 42 -60 42 -126 20 Z"))
                    for (data in listOf("M-160 -20 L80 -140", "M-150 70 L160 -80", "M-70 -140 L60 -220")) line(this, data, solid(0x5CE1E6), 32f)
                }
                rotated(canvas, pose.sway * 14, 0f, -290f) {
                    for (angle in 0 until 360 step 60) turned(canvas, 0f, -308f, angle.toFloat()) { line(canvas, "M0 0 L0 -44", gold, 22f) }
                    oval(canvas, 0f, -308f, 24f, 24f, gold)
                }
            }
            Headwear.WizardHat -> turned(canvas, 410f, 268f, -10f) {
                val cloth = solid(0x3B2A8C)
                rotated(canvas, pose.sway * 4, 0f, 0f) {
                    shape(canvas, "M-150 10 C -90 -120 -70 -240 40 -330 C 70 -300 96 -290 130 -292 C 90 -250 96 -120 150 10 Z", cloth)
                    turned(canvas, -20f, -90f, 12f, 0.9f) { fill(canvas, star, gold) }
                    turned(canvas, 48f, -190f, -10f, 0.6f) { fill(canvas, star, gold) }
                    turned(canvas, 78f, -60f, 30f, 0.5f) { fill(canvas, star, gold) }
                }
                shape(canvas, "M-262 30 C -180 -30 180 -30 262 30 C 180 84 -180 84 -262 30 Z", cloth)
                line(canvas, "M-150 6 C -60 28 60 28 150 6", gold, 26f)
            }
            Headwear.SantaHat -> turned(canvas, 410f, 276f, -10f) {
                rotated(canvas, pose.sway * 7, 0f, 0f) {
                    shape(canvas, "M-170 6 C -150 -150 -20 -270 110 -236 C 210 -210 262 -130 268 -40 C 210 -110 176 -120 150 -110 C 170 -60 170 -30 168 6 Z", solid(0xE5383B))
                    oval(canvas, 268f, -28f, 48f, 48f, WHITE, 22f)
                }
                box(canvas, -206f, -26f, 206f, 56f, 42f, WHITE, 24f)
            }
            Headwear.Cap -> {
                shape(canvas, "M214 344 C 236 190 380 170 512 176 C 650 170 786 200 810 344 C 700 300 330 300 214 344 Z", solid(0x2F80ED))
                shape(canvas, "M226 336 C 130 330 60 370 36 420 C 140 404 270 372 392 316 C 330 316 270 324 226 336 Z", solid(0x1B5FC1))
                line(canvas, "M512 180 L512 300 M360 196 C 330 230 320 270 318 306 M664 196 C 694 230 704 270 706 306", INK.alpha(0.47f), 10f)
                oval(canvas, 512f, 176f, 24f, 16f, solid(0x1B5FC1), 16f)
            }
            Headwear.Flower -> turned(canvas, 330f, 296f, pose.sway * 10) {
                for (angle in 0 until 360 step 60) turned(canvas, 0f, 0f, angle.toFloat()) { oval(canvas, 0f, -62f, 40f, 46f, solid(0xFF8AC4), 20f) }
                oval(canvas, 0f, 0f, 42f, 42f, gold, 18f)
            }
            Headwear.Helmet -> {
                oval(canvas, 512f, 552f, 450f, 450f, WHITE.alpha(0.09f))
                line(canvas, path, INK, 46f)
                line(canvas, path, solid(0xEAF1FF), 28f)
                line(canvas, "M152 440 C 180 330 250 244 356 196", WHITE.alpha(0.85f), 30f)
                box(canvas, 396f, 944f, 632f, 1012f, 20f, solid(0xFF7A1A), 22f)
            }
        }
    }

    private fun drawExtra(canvas: Canvas, extra: Extra, pose: Pose) {
        when (extra) {
            Extra.None, Extra.Wings, Extra.Scarf -> Unit
            Extra.BowTie -> turned(canvas, 512f, 912f, pose.sway * 3) {
                shape(canvas, "M-14 0 L-134 -66 L-134 66 Z", solid(0xE0B84C), 22f)
                shape(canvas, "M14 0 L134 -66 L134 66 Z", solid(0xE0B84C), 22f)
                oval(canvas, 0f, 0f, 28f, 28f, solid(0xF7E2A0), 20f)
            }
            Extra.Lollipop -> turned(canvas, 800f, 742f, pose.sway * 6) {
                line(canvas, "M16 100 L46 256", INK, 40f)
                line(canvas, "M16 100 L46 256", WHITE, 18f)
                oval(canvas, 0f, 0f, 104f, 104f, solid(0x5CE1E6), 26f)
                line(canvas, "M0 0 C 26 -24 48 10 24 34 C -10 62 -62 32 -58 -16 C -52 -70 22 -88 62 -48", WHITE, 18f)
            }
            Extra.Pencil -> turned(canvas, 878f, 830f, 32 + pose.sway * 7) {
                shape(canvas, "M-32 -110 L32 -110 L32 90 L0 160 L-32 90 Z", solid(0xFFC23D), 20f)
                shape(canvas, "M-32 -156 L32 -156 L32 -110 L-32 -110 Z", solid(0xFF7AB6), 20f)
                fill(canvas, "M-12 134 L12 134 L0 160 Z", INK)
            }
            Extra.Popcorn -> turned(canvas, 806f, 800f, pose.sway * 5) {
                for ((x, y) in listOf(-64f to -92f, 0f to -124f, 62f to -92f, -30f to -78f, 32f to -76f)) oval(canvas, x, y, 42f, 38f, solid(0xFFF1C4), 18f)
                shape(canvas, "M-104 -64 L104 -64 L78 150 L-78 150 Z", WHITE)
                fill(
                    canvas, "M-92 -52 L-50 -52 L-40 138 L-68 138 Z M-14 -52 L22 -52 L16 138 L-10 138 Z M58 -52 L92 -52 L68 138 L42 138 Z", solid(0xE5383B),
                )
            }
        }
    }

    // Kleine Teile, die beim Antippen wegfliegen

    enum class Bit { Heart, Star, Note, Dot, Sleep }

    fun drawBit(canvas: Canvas, bit: Bit, x: Float, y: Float, angle: Float, scale: Float, color: Int, opacity: Float) = turned(canvas, x, y, angle, scale) {
        val (ink, fill) = INK.alpha(opacity) to color.alpha(opacity)
        when (bit) {
            Bit.Dot -> oval(canvas, 0f, 0f, 24f, 24f, fill)
            Bit.Sleep -> {
                line(canvas, "M-24 -28 L24 -28 L-24 28 L24 28", ink, 26f)
                line(canvas, "M-24 -28 L24 -28 L-24 28 L24 28", fill, 12f)
            }
            else -> {
                val shape = if (bit == Bit.Star) star else svg(if (bit == Bit.Heart) HEART else NOTE)
                line(canvas, shape, ink, 14f)
                fill(canvas, shape, fill)
            }
        }
    }

    companion object {
        const val SIDE = 1024f
        private val INK = 0xFF1A0B2E.toInt()
        /** Unterkante des Körpers. Dort steht die Figur, um diesen Punkt kippt und staucht sie sich. */
        private const val FOOT_X = 512f
        private const val FOOT_Y = 903f

        private const val BODY =
            "M512 250 C 590 228 690 238 762 300 C 832 360 870 450 870 545 C 870 750 720 903 512 903 C 304 903 154 750 154 545 C 154 450 192 360 262 300 C 334 238 434 228 512 250 Z"
        private const val BODY_SHADE = "M190 684 C 300 800 420 814 512 814 C 690 812 812 720 838 560 C 850 760 700 886 512 886 C 340 886 230 800 190 684 Z"
        private const val BODY_LIGHT = "M452 270 C 300 258 186 390 186 530 C 186 580 204 606 236 601 C 240 430 300 310 452 270 Z"
        private const val LEAF = "M556 187 C 622 86 730 88 800 138 C 752 244 640 240 556 187 Z"
        private const val STEM = "M513 250 C 508 190 526 146 566 112"
        private const val BEAK = "M448 620 C 448 602 458 598 474 607 L 626 696 C 644 707 644 724 626 734 L 474 822 C 458 831 448 828 448 810 Z"
        private const val HEART = "M0 38 C -62 -4 -44 -46 -18 -40 C -6 -38 0 -26 0 -22 C 0 -26 6 -38 18 -40 C 44 -46 62 -4 0 38 Z"
        private const val NOTE = "M-14 26 A 15 12 0 1 1 -14 25 L -14 -36 L 28 -46 L 28 14 A 15 12 0 1 1 28 13 L 28 -26 L -4 -18 L -4 26 Z"
        private const val PIXEL_GLASSES =
            "M192 398 L836 398 L836 452 L812 452 L812 506 L786 506 L786 560 L760 560 L760 610 L600 610 L600 560 L574 560 L574 506 L548 506 L548 470 L480 470 L480 506 L454 506 " +
                "L454 560 L428 560 L428 610 L268 610 L268 560 L242 560 L242 506 L216 506 L216 452 L192 452 Z"
        private val SPRINKLES = listOf(
            listOf(350, 300, 40, 0xFFF27A), listOf(470, 310, 75, 0x5CE1E6), listOf(610, 290, 110, 0xFFFFFF), listOf(720, 330, 30, 0xFFF27A), listOf(240, 420, 100, 0x5CE1E6),
            listOf(800, 450, 80, 0x5CE1E6), listOf(215, 700, 130, 0xFFF27A), listOf(300, 790, 20, 0xFFFFFF), listOf(400, 850, 70, 0x5CE1E6), listOf(560, 860, 10, 0xFFF27A),
            listOf(690, 800, 50, 0xFFFFFF), listOf(800, 690, 120, 0xFFF27A), listOf(210, 560, 60, 0xFFFFFF), listOf(690, 620, 15, 0x5CE1E6),
        )

        private fun solid(hex: Int) = 0xFF000000.toInt() or hex

        private val known = HashMap<String, Path>()
        private fun svg(data: String): Path = known.getOrPut(data) { PathParser.createPathFromPathData(data) }

        private val star = Path().apply {
            for (index in 0 until 10) {
                val (angle, radius) = index * PI / 5 - PI / 2 to if (index % 2 == 0) 42 else 18
                val (x, y) = (cos(angle) * radius).toFloat() to (sin(angle) * radius).toFloat()
                if (index == 0) moveTo(x, y) else lineTo(x, y)
            }
            close()
        }
    }
}
