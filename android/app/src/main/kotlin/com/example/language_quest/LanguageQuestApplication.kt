package com.example.language_quest

import android.app.Application

class LanguageQuestApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        if (LanguageQuestWidgetProvider.hasWidgets(this)) {
            WidgetRealtimeUpdater.ensureStarted(this)
        }
    }
}
