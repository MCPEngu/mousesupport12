#ifndef MS12_PREFS_H
#define MS12_PREFS_H

#define MS12_PREFS_DOMAIN      "com.mcpengu.mousesupport12"
#define MS12_PREFS_PLIST_PATH  @"/var/mobile/Library/Preferences/com.mcpengu.mousesupport12.plist"
#define MS12_PREFS_NOTIFY_NAME "com.mcpengu.mousesupport12/ReloadPrefs"
#define MS12_CENTER_NOTIFY     "com.mcpengu.mousesupport12/CenterCursor"
#define MS12_SCREEN_WAKE_NOTIFY "com.mcpengu.mousesupport12/ScreenDidWake"
#define MS12_AUDIO_COEX_NOTIFY  "com.mcpengu.mousesupport12/AudioCoexChanged"
#define MS12_AUDIO_COEX_A2DP    (1ULL << 0)
#define MS12_AUDIO_COEX_SCO     (1ULL << 1)
#define MS12_AUDIO_COEX_MULTI3  (1ULL << 2)

#define MS12_PREF_KEY_AUTO_HIDE_ON_IDLE    @"autoHideOnIdle"
#define MS12_PREF_KEY_AUTO_HIDE_SECONDS    @"autoHideSeconds"
#define MS12_PREF_KEY_HIDE_ON_SCREEN_TOUCH @"hideOnScreenTouch"

typedef NS_ENUM(NSInteger, MS12CursorStyle) {
    MS12CursorStyleArrow  = 0,
    MS12CursorStyleCircle = 1,
};

typedef NS_ENUM(NSInteger, MS12ButtonAction) {
    MS12ButtonActionNone               = 0,
    MS12ButtonActionHome               = 1,
    MS12ButtonActionAppSwitcher        = 2,
    MS12ButtonActionBackSwipe          = 3,
    MS12ButtonActionControlCenter      = 4,
    MS12ButtonActionNotificationCenter = 5,
    MS12ButtonActionLockScreen         = 6,
};

#endif /* MS12_PREFS_H */
