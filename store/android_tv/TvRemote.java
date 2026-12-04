package com.godot.game;

import android.app.UiModeManager;
import android.content.Context;
import android.content.res.Configuration;
import android.view.InputDevice;
import android.view.KeyEvent;

final class TvRemote {
    private TvRemote() {}

    static KeyEvent normalize(Context context, KeyEvent event) {
        int key = event.getKeyCode();
        if (key < KeyEvent.KEYCODE_DPAD_UP || key > KeyEvent.KEYCODE_DPAD_CENTER) {
            return event;
        }

        UiModeManager mode = context.getSystemService(UiModeManager.class);
        if (mode == null || mode.getCurrentModeType() != Configuration.UI_MODE_TYPE_TELEVISION) {
            return event;
        }

        if (key == KeyEvent.KEYCODE_DPAD_CENTER) {
            key = KeyEvent.KEYCODE_ENTER;
        } else if (event.getSource() == InputDevice.SOURCE_KEYBOARD) {
            return event;
        }

        // Godot handles SOURCE_DPAD as a joystick but only registers gamepad devices.
        return new KeyEvent(event.getDownTime(), event.getEventTime(), event.getAction(), key,
                event.getRepeatCount(), event.getMetaState(), event.getDeviceId(), 0,
                event.getFlags(), InputDevice.SOURCE_KEYBOARD);
    }
}
