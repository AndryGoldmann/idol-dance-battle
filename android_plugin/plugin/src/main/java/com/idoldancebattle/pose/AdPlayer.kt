package com.idoldancebattle.pose

import android.app.Activity
import android.util.Log
import com.google.android.libraries.ads.mobile.sdk.MobileAds
import com.google.android.libraries.ads.mobile.sdk.common.AdLoadCallback
import com.google.android.libraries.ads.mobile.sdk.common.AdRequest
import com.google.android.libraries.ads.mobile.sdk.common.AgeRestrictedTreatment
import com.google.android.libraries.ads.mobile.sdk.common.FullScreenContentError
import com.google.android.libraries.ads.mobile.sdk.common.LoadAdError
import com.google.android.libraries.ads.mobile.sdk.common.RequestConfiguration
import com.google.android.libraries.ads.mobile.sdk.initialization.InitializationConfig
import com.google.android.libraries.ads.mobile.sdk.rewarded.RewardedAd
import com.google.android.libraries.ads.mobile.sdk.rewarded.RewardedAdEventCallback
import com.google.android.ump.ConsentDebugSettings
import com.google.android.ump.ConsentInformation
import com.google.android.ump.ConsentRequestParameters
import com.google.android.ump.FormError
import com.google.android.ump.UserMessagingPlatform

/**
 * One rewarded ad from Google AdMob, only when the player asks for it.
 *
 * Nothing here runs when the game starts: Google's consent and ad libraries are first contacted when
 * the player agrees to watch an ad (or opens the ad privacy choices). No ad is loaded in advance.
 *
 * The IDs come from gradle.properties: Google's public test IDs in debug builds (test ads only, no
 * income), the game's own IDs in release builds (real ads).
 *
 * Call from the main thread. emit(state, detail) may be called from any thread:
 *   "rewarded"             the player earned the reward
 *   "closed"               the ad was closed (after "rewarded", or without it: no reward)
 *   "unavailable"          no ad could be shown (detail = why, for the log)
 *   "privacy_done"         the ad privacy choices were closed
 *   "privacy_not_needed"   there is nothing to choose where the player is
 *   "privacy_unavailable"  the choices couldn't be opened (detail = why)
 */
class AdPlayer(private val activity: Activity, private val emit: (String, String) -> Unit) {

    companion object {
        private const val TAG = "IdolAds"
    }

    private val consent: ConsentInformation = UserMessagingPlatform.getConsentInformation(activity)

    /** Counts requests. An answer to an older or cancelled request is ignored. */
    private var current = 0

    /** Set by the plugin: an ad that finishes loading while the player is in another app isn't shown. */
    @Volatile var inForeground = true

    /** Asks for consent where the law requires it, then loads one ad and shows it. */
    fun show() {
        val job = ++current
        consent.requestConsentInfoUpdate(
            activity,
            ConsentRequestParameters.Builder().build(),
            {
                if (job == current) {
                    UserMessagingPlatform.loadAndShowConsentFormIfRequired(activity) { error ->
                        logConsent(error)
                        load(job)
                    }
                }
            },
            { error ->
                logConsent(error)
                load(job)  // Offline, for example. canRequestAds() then knows the last answer.
            },
        )
    }

    /** The player doesn't want to wait any longer: an ad that still arrives is thrown away. */
    fun cancel() {
        current++
    }

    /** Lets the player see or change the consent they gave (required in the EEA and the UK). */
    fun showPrivacyChoices() {
        val job = ++current
        val request = ConsentRequestParameters.Builder()
        if (BuildConfig.DEBUG) {
            // Test builds act as if the phone were in Europe, so the prompt can be tried anywhere.
            request.setConsentDebugSettings(
                ConsentDebugSettings.Builder(activity)
                    .setDebugGeography(ConsentDebugSettings.DebugGeography.DEBUG_GEOGRAPHY_EEA)
                    .setForceTesting(true)
                    .build()
            )
        }
        consent.requestConsentInfoUpdate(
            activity,
            request.build(),
            {
                if (job == current) {
                    if (consent.consentStatus == ConsentInformation.ConsentStatus.REQUIRED) {
                        UserMessagingPlatform.loadAndShowConsentFormIfRequired(activity, ::privacyClosed)
                    } else if (consent.privacyOptionsRequirementStatus ==
                        ConsentInformation.PrivacyOptionsRequirementStatus.REQUIRED) {
                        UserMessagingPlatform.showPrivacyOptionsForm(activity, ::privacyClosed)
                    } else {
                        emit("privacy_not_needed", "")
                    }
                }
            },
            { error -> if (job == current) privacyClosed(error) },
        )
    }

    private fun privacyClosed(error: FormError?) {
        logConsent(error)
        if (error == null) emit("privacy_done", "") else emit("privacy_unavailable", error.message ?: "")
    }

    private fun load(job: Int) {
        if (job != current) return
        if (!consent.canRequestAds()) {
            emit("unavailable", "no consent status")
            return
        }
        Thread({
            try {
                start()
                RewardedAd.load(
                    AdRequest.Builder(BuildConfig.ADMOB_REWARDED_UNIT).build(),
                    object : AdLoadCallback<RewardedAd> {
                        override fun onAdLoaded(ad: RewardedAd) = activity.runOnUiThread { present(job, ad) }

                        override fun onAdFailedToLoad(adError: LoadAdError) = fail(job, adError.message)
                    },
                )
            } catch (e: Exception) {
                Log.e(TAG, "Could not start the ad library", e)
                fail(job, e.message ?: "")
            }
        }, "IdolAdLoad").start()
    }

    /** Starts the ad library once. Must not run on the main thread. */
    @Synchronized
    private fun start() {
        if (MobileAds.isInitialized) return
        // Many players are teenagers and the game doesn't ask for their age, so every request is
        // marked "teen": no personalized ads. Ads rated above PG are left out too.
        val request = RequestConfiguration.Builder()
            .setAgeRestrictedTreatment(AgeRestrictedTreatment.TEEN)
            .setMaxAdContentRating(RequestConfiguration.MaxAdContentRating.MAX_AD_CONTENT_RATING_PG)
            .setCoarseLocationCollectionEnabled(false)
            .build()
        MobileAds.initialize(
            activity.applicationContext,
            InitializationConfig.Builder(BuildConfig.ADMOB_APP_ID).setRequestConfiguration(request).build(),
        )
    }

    private fun present(job: Int, ad: RewardedAd) {
        if (job != current) {
            ad.destroy()
            return
        }
        if (!inForeground || activity.isFinishing) {
            ad.destroy()
            fail(job, "the game isn't on screen")
            return
        }
        ad.adEventCallback = object : RewardedAdEventCallback {
            override fun onAdDismissedFullScreenContent() = emit("closed", "")

            override fun onAdFailedToShowFullScreenContent(fullScreenContentError: FullScreenContentError) =
                fail(job, fullScreenContentError.message)
        }
        ad.setImmersiveMode(true)
        ad.show(activity) { emit("rewarded", "") }
    }

    private fun fail(job: Int, why: String) = activity.runOnUiThread {
        if (job == current) emit("unavailable", why)
    }

    private fun logConsent(error: FormError?) {
        if (error != null) Log.w(TAG, "consent: ${error.errorCode} ${error.message}")
    }
}
