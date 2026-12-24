package com.example.receipt_generator

import android.provider.ContactsContract.CommonDataKinds.Phone
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val DEVICE_ID_CHANNEL = "com.example.receipt_generator/device_id"
    private val CONTACTS_CHANNEL = "com.example.receipt_generator/contacts"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, DEVICE_ID_CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method == "getDeviceId") {
                    val androidId = Settings.Secure.getString(
                        contentResolver,
                        Settings.Secure.ANDROID_ID
                    )
                    result.success(androidId)
                } else {
                    result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CONTACTS_CHANNEL)
            .setMethodCallHandler { call, result ->
                if (call.method == "getPhoneContacts") {
                    // Off the main thread so a long contact list cannot freeze the screen.
                    Thread {
                        try {
                            val contacts = readPhoneContacts()
                            runOnUiThread { result.success(contacts) }
                        } catch (e: Exception) {
                            runOnUiThread {
                                result.error("CONTACTS_FAILED", e.message, null)
                            }
                        }
                    }.start()
                } else {
                    result.notImplemented()
                }
            }
    }

    private fun readPhoneContacts(): List<Map<String, String>> {
        val contacts = mutableListOf<Map<String, String>>()
        contentResolver.query(
            Phone.CONTENT_URI,
            arrayOf(Phone.DISPLAY_NAME, Phone.NUMBER),
            null,
            null,
            null
        )?.use { cursor ->
            val nameColumn = cursor.getColumnIndexOrThrow(Phone.DISPLAY_NAME)
            val numberColumn = cursor.getColumnIndexOrThrow(Phone.NUMBER)
            while (cursor.moveToNext()) {
                val name = cursor.getString(nameColumn) ?: continue
                val number = cursor.getString(numberColumn) ?: continue
                contacts.add(mapOf("name" to name, "number" to number))
            }
        }
        return contacts
    }
}