package com.example.course_app

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.ActivityNotFoundException
import android.content.Intent
import android.os.Build
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    // 카카오톡 초대 카드 버튼으로 열린 주소 (kakao{앱 키}://kakaolink?invite=코드).
    // 앱(Dart)이 준비되면 "takeInviteLink"로 가져간다. (services/invite_link_service.dart)
    private var pendingInviteLink: String? = null
    private var inviteChannel: MethodChannel? = null

    private fun inviteLinkOf(intent: Intent?): String? {
        if (intent == null || intent.action != Intent.ACTION_VIEW) return null
        val data = intent.data ?: return null
        if (data.scheme?.startsWith("kakao") != true || data.host != "kakaolink") return null
        return data.toString()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        // 앱이 켜져 있을 때 버튼을 누른 경우: 맡아 두고 앱에 알린다.
        inviteLinkOf(intent)?.let {
            pendingInviteLink = it
            inviteChannel?.invokeMethod("inviteLinkArrived", null)
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // 앱이 꺼져 있다가 버튼으로 켜진 경우 (화면을 돌려 다시 만들어질 때는 이미 처리했으므로 빼고)
        if (savedInstanceState == null) pendingInviteLink = inviteLinkOf(intent)
        // 모임 푸시 알림 채널 (AndroidManifest의 default_notification_channel_id "group").
        // 안드로이드 8 이상은 채널이 있어야 알림이 뜨고, 설정 > 알림에 "모임 알림"으로 보인다.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel("group", "모임 알림", NotificationManager.IMPORTANCE_HIGH).apply {
                description = "투표 시작, 코스 확정, 수정 요청 같은 모임 소식"
            }
            getSystemService(NotificationManager::class.java)?.createNotificationChannel(channel)
            // 2026-12-07 약속 전날 알림 (functions/reminders.js, channelId "schedule")
            val schedule = NotificationChannel("schedule", "일정 알림", NotificationManager.IMPORTANCE_HIGH).apply {
                description = "내일 일정 시각, 만나는 곳, 날씨"
            }
            getSystemService(NotificationManager::class.java)?.createNotificationChannel(schedule)
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        inviteChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "course_app/invite").apply {
            setMethodCallHandler { call, result ->
                if (call.method == "takeInviteLink") {
                    result.success(pendingInviteLink)
                    pendingInviteLink = null
                } else {
                    result.notImplemented()
                }
            }
        }

        // 모임 초대: 카카오톡이 있으면 공유 창을 거치지 않고 카카오톡으로 바로 보낸다.
        // 카카오톡이 없으면 false를 돌려주고, 앱(Dart)이 폰 공유 창을 연다. (group_lobby_screen.dart)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "course_app/share")
            .setMethodCallHandler { call, result ->
                if (call.method != "shareToKakaoTalk") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val intent = Intent(Intent.ACTION_SEND).apply {
                    type = "text/plain"
                    setPackage("com.kakao.talk")
                    putExtra(Intent.EXTRA_TEXT, call.argument<String>("text") ?: "")
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                try {
                    startActivity(intent)
                    result.success(true)
                } catch (e: ActivityNotFoundException) {
                    result.success(false)
                }
            }
    }
}
