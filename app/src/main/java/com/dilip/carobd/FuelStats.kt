package com.dilip.carobd

import java.util.Calendar
import java.util.Locale

/** A figure split by calendar period: all time, this year, this month, previous year, previous month. */
class Period(val total: Double, val thisYear: Double, val prevYear: Double, val thisMonth: Double, val prevMonth: Double)

class MonthStat(val label: String, val cost: Double, val qty: Double, val km: Double, val fills: Int)

/** The numbers behind the Stats page (Fill-ups, Costs, Distance) and the Charts page, worked out from the fuel log. */
object FuelStats {
    class Result(
        val count: Period, val qty: Period, val cost: Period, val dist: Period,
        val minFill: Double?, val maxFill: Double?,
        val econAvg: Double?, val econBest: Double?, val econWorst: Double?,
        val lowBill: Double?, val highBill: Double?, val bestPrice: Double?, val worstPrice: Double?,
        val ckmAvg: Double?, val ckmBest: Double?, val ckmWorst: Double?,
        val costPerDay: Double?, val costPerMonth: Double?,
        val distTotal: Double, val lastOdo: Double, val kmPerDay: Double?, val kmPerMonth: Double?,
        val months: List<MonthStat>, val days: Int
    )

    private fun ym(t: Long): Int { val c = Calendar.getInstance(); c.timeInMillis = t; return c.get(Calendar.YEAR) * 12 + c.get(Calendar.MONTH) }

    /** [info] is the analysed log (any order); [now] is injected so tests do not depend on today's date. */
    fun compute(info: List<FillInfo>, now: Long = System.currentTimeMillis()): Result {
        val cur = ym(now); val curYear = cur / 12
        fun per(sel: (FillInfo) -> Double): Period {
            var tot = 0.0; var ty = 0.0; var py = 0.0; var tm = 0.0; var pm = 0.0
            for (i in info) {
                val v = sel(i); val k = ym(i.log.t)
                tot += v
                if (k / 12 == curYear) ty += v
                if (k / 12 == curYear - 1) py += v
                if (k == cur) tm += v
                if (k == cur - 1) pm += v
            }
            return Period(tot, ty, py, tm, pm)
        }
        val logs = info.map { it.log }
        val asc = logs.sortedBy { it.odo }
        val econs = info.mapNotNull { it.econ }
        val bills = logs.filter { it.cost > 0 }.map { it.cost }
        val prices = logs.filter { it.qty > 0 && it.cost > 0 }.map { it.cost / it.qty }
        val ckm = info.filter { it.sinceKm > 0 && it.log.cost > 0 }.map { it.log.cost / it.sinceKm }
        val firstT = logs.minOfOrNull { it.t }; val lastT = logs.maxOfOrNull { it.t }
        val days = if (firstT != null && lastT != null) maxOf(1, ((lastT - firstT) / 86_400_000L).toInt()) else 0
        val spend = logs.sumOf { it.cost }
        val distTotal = if (asc.size > 1) asc.last().odo - asc.first().odo else 0.0
        val monthsF = days / 30.4375
        // last 12 calendar months, oldest first
        val fmt = java.text.SimpleDateFormat("MMM", Locale.getDefault())
        val months = (11 downTo 0).map { back ->
            val k = cur - back
            val c = Calendar.getInstance().apply { set(Calendar.YEAR, k / 12); set(Calendar.MONTH, k % 12); set(Calendar.DAY_OF_MONTH, 1) }
            val m = info.filter { ym(it.log.t) == k }
            MonthStat(fmt.format(c.time), m.sumOf { it.log.cost }, m.sumOf { it.log.qty }, m.sumOf { it.sinceKm }, m.size)
        }
        return Result(
            per { 1.0 }, per { it.log.qty }, per { it.log.cost }, per { it.sinceKm },
            logs.filter { it.qty > 0 }.minOfOrNull { it.qty }, logs.maxOfOrNull { it.qty },
            econs.takeIf { it.isNotEmpty() }?.average(), econs.maxOrNull(), econs.minOrNull(),
            bills.minOrNull(), bills.maxOrNull(), prices.minOrNull(), prices.maxOrNull(),
            ckm.takeIf { it.isNotEmpty() }?.average(), ckm.minOrNull(), ckm.maxOrNull(),
            if (days > 0) spend / days else null, if (monthsF >= 1.0) spend / monthsF else if (days > 0) spend else null,
            distTotal, asc.lastOrNull()?.odo ?: 0.0, if (days > 0 && distTotal > 0) distTotal / days else null,
            if (monthsF >= 1.0 && distTotal > 0) distTotal / monthsF else if (days > 0 && distTotal > 0) distTotal else null,
            months, days
        )
    }

    /** Moving average over [n] values (shorter at the start). */
    fun movingAvg(v: List<Double>, n: Int = 3): List<Double> = v.indices.map { i -> v.subList(maxOf(0, i - n + 1), i + 1).average() }
}
