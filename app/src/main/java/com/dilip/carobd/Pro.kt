package com.dilip.carobd

import android.app.Activity
import android.app.AlertDialog
import android.content.Context
import com.android.billingclient.api.AcknowledgePurchaseParams
import com.android.billingclient.api.BillingClient
import com.android.billingclient.api.BillingClientStateListener
import com.android.billingclient.api.BillingFlowParams
import com.android.billingclient.api.BillingResult
import com.android.billingclient.api.PendingPurchasesParams
import com.android.billingclient.api.ProductDetails
import com.android.billingclient.api.Purchase
import com.android.billingclient.api.PurchasesUpdatedListener
import com.android.billingclient.api.QueryProductDetailsParams
import com.android.billingclient.api.QueryPurchasesParams

/**
 * Pro unlock: one lifetime purchase or a yearly subscription, both through Google Play Billing.
 * Only the Google Play build (built with -Pgated=true) locks Pro features; the sideload APK is fully unlocked.
 * The free app keeps live data, fault codes, trips, fuel, garage, documents and backup.
 */
object Pro {
    const val LIFETIME = "pro_lifetime"
    const val YEARLY = "pro_yearly"
    private const val GRACE_MS = 7L * 24 * 3600 * 1000

    /** Pages that need Pro, with the benefit shown in the paywall. */
    val pages = mapOf(
        "Vision" to "Drive vision (ADAS)", "Signs" to "ADAS and sign recognition", "Reset" to "Service reset", "TripReplay" to "Trip replay",
    )

    @Volatile var gated: Boolean = BuildConfig.GATED
    val details = HashMap<String, ProductDetails>()
    @Volatile var status = ""
    private var client: BillingClient? = null
    private var onChange: (() -> Unit)? = null

    fun isPro(): Boolean {
        if (!gated) return true
        if (Prefs.proLifetime) return true
        return Prefs.proSub && System.currentTimeMillis() - Prefs.proChecked < GRACE_MS
    }

    /** True when the feature may be used; otherwise shows the Pro dialog. */
    fun allow(a: MainActivity, feature: String): Boolean {
        if (isPro()) return true
        try {
            AlertDialog.Builder(a, android.R.style.Theme_Material_Dialog_Alert).setTitle("$feature is a Pro feature")
                .setMessage("Pro unlocks Drive vision (ADAS), the road assistant, voice commands, service reset and trip replay.\n\nLive data, fault codes, trips, fuel, garage, documents and backup stay free.")
                .setPositiveButton("See Pro") { _, _ -> a.show("Pro") }.setNegativeButton("Not now", null).show()
        } catch (_: Throwable) {}
        return false
    }

    private val listener = PurchasesUpdatedListener { r, list ->
        if (r.responseCode == BillingClient.BillingResponseCode.OK && list != null) handle(list)
        else if (r.responseCode == BillingClient.BillingResponseCode.USER_CANCELED) status = "Purchase cancelled"
        else status = "Purchase not completed (${r.debugMessage.ifBlank { "code " + r.responseCode }})"
        onChange?.invoke()
    }

    private fun handle(list: List<Purchase>) {
        for (p in list) {
            if (p.purchaseState != Purchase.PurchaseState.PURCHASED) { status = "Payment pending – Pro unlocks when it completes"; continue }
            if (!p.isAcknowledged) client?.acknowledgePurchase(AcknowledgePurchaseParams.newBuilder().setPurchaseToken(p.purchaseToken).build()) { }
            if (p.products.contains(LIFETIME)) Prefs.proLifetime = true
            if (p.products.contains(YEARLY)) { Prefs.proSub = true; Prefs.proChecked = System.currentTimeMillis() }
            status = "Pro is active. Thank you!"
        }
    }

    /** Connects to Google Play, refreshes what the user owns and the prices. Safe to call often; does nothing on sideloaded builds. */
    fun start(ctx: Context, changed: (() -> Unit)? = null) {
        if (!gated) return
        if (changed != null) onChange = changed
        try {
            val c = client ?: BillingClient.newBuilder(ctx.applicationContext).setListener(listener)
                .enablePendingPurchases(PendingPurchasesParams.newBuilder().enableOneTimeProducts().build()).build().also { client = it }
            if (c.isReady) { refresh(c); return }
            c.startConnection(object : BillingClientStateListener {
                override fun onBillingSetupFinished(r: BillingResult) { if (r.responseCode == BillingClient.BillingResponseCode.OK) refresh(c) else { status = "Google Play billing is not available here"; onChange?.invoke() } }
                override fun onBillingServiceDisconnected() {}
            })
        } catch (e: Throwable) { status = "Billing unavailable: ${e.message}" }
    }

    private fun refresh(c: BillingClient) {
        c.queryPurchasesAsync(QueryPurchasesParams.newBuilder().setProductType(BillingClient.ProductType.INAPP).build()) { r, list ->
            if (r.responseCode == BillingClient.BillingResponseCode.OK) { Prefs.proLifetime = list.any { it.purchaseState == Purchase.PurchaseState.PURCHASED && it.products.contains(LIFETIME) }; handle(list) }
            c.queryPurchasesAsync(QueryPurchasesParams.newBuilder().setProductType(BillingClient.ProductType.SUBS).build()) { r2, l2 ->
                if (r2.responseCode == BillingClient.BillingResponseCode.OK) {
                    Prefs.proSub = l2.any { it.purchaseState == Purchase.PurchaseState.PURCHASED && it.products.contains(YEARLY) }
                    if (Prefs.proSub) Prefs.proChecked = System.currentTimeMillis()
                    handle(l2)
                }
                onChange?.invoke()
            }
        }
        for ((id, type) in listOf(LIFETIME to BillingClient.ProductType.INAPP, YEARLY to BillingClient.ProductType.SUBS)) {
            c.queryProductDetailsAsync(QueryProductDetailsParams.newBuilder().setProductList(listOf(QueryProductDetailsParams.Product.newBuilder().setProductId(id).setProductType(type).build())).build()) { r, l ->
                if (r.responseCode == BillingClient.BillingResponseCode.OK) l.firstOrNull()?.let { details[id] = it }
                onChange?.invoke()
            }
        }
    }

    fun price(id: String): String? {
        val d = details[id] ?: return null
        return if (id == YEARLY) d.subscriptionOfferDetails?.firstOrNull()?.pricingPhases?.pricingPhaseList?.lastOrNull()?.formattedPrice
        else d.oneTimePurchaseOfferDetails?.formattedPrice
    }

    fun buy(a: Activity, id: String) {
        val d = details[id]
        val c = client
        if (d == null || c == null || !c.isReady) { status = "Prices are not loaded yet. Check your internet and the Google Play app, then try again."; onChange?.invoke(); return }
        val pb = BillingFlowParams.ProductDetailsParams.newBuilder().setProductDetails(d)
        if (id == YEARLY) { val tok = d.subscriptionOfferDetails?.firstOrNull()?.offerToken ?: return; pb.setOfferToken(tok) }
        val r = c.launchBillingFlow(a, BillingFlowParams.newBuilder().setProductDetailsParamsList(listOf(pb.build())).build())
        if (r.responseCode != BillingClient.BillingResponseCode.OK) { status = "Could not start the purchase (${r.debugMessage})"; onChange?.invoke() }
    }

    fun end() { try { client?.endConnection() } catch (_: Throwable) {}; client = null }
}
