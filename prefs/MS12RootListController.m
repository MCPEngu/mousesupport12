#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>
#import <UIKit/UIKit.h>
#import "MS12Prefs.h"

@interface MS12RootListController : PSListController {
    NSMutableDictionary *_cachedSettings;
    uint64_t _writeGen;
    BOOL _dirty;
}
@end

@implementation MS12RootListController

- (void)loadCachedSettings {
    NSMutableDictionary *disk = [NSMutableDictionary dictionaryWithContentsOfFile:MS12_PREFS_PLIST_PATH];
    _cachedSettings = disk ?: [NSMutableDictionary dictionary];
}

- (void)flushPreferencesNow {
    if (!_dirty || !_cachedSettings) return;
    _dirty = NO;
    [_cachedSettings writeToFile:MS12_PREFS_PLIST_PATH atomically:YES];
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         CFSTR(MS12_PREFS_NOTIFY_NAME),
                                         NULL,
                                         NULL,
                                         true);
}

- (BOOL)isAutoHideOnIdleEnabled {
    if (!_cachedSettings) {
        [self loadCachedSettings];
    }
    id val = _cachedSettings[MS12_PREF_KEY_AUTO_HIDE_ON_IDLE];
    return val ? [val boolValue] : YES;
}

- (void)updateAutoHideSliderEnabledAnimated:(BOOL)animated {
    if (!_specifiers) return;
    PSSpecifier *sliderSpec = [self specifierForID:MS12_PREF_KEY_AUTO_HIDE_SECONDS];
    if (!sliderSpec) return;

    BOOL idleEnabled = [self isAutoHideOnIdleEnabled];
    id curProp = [sliderSpec propertyForKey:@"enabled"];
    BOOL curEnabled = curProp ? [curProp boolValue] : YES;
    if (curEnabled != idleEnabled) {
        [sliderSpec setProperty:@(idleEnabled) forKey:@"enabled"];
        [self reloadSpecifier:sliderSpec animated:animated];
    }
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    if (!_dirty) {
        [self loadCachedSettings];
        if (_specifiers) {
            [self updateAutoHideSliderEnabledAnimated:NO];
        }
    }
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    if (_dirty) {
        [self flushPreferencesNow];
    }
}

- (NSArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
        BOOL idleEnabled = [self isAutoHideOnIdleEnabled];
        for (PSSpecifier *spec in _specifiers) {
            NSString *key = [spec propertyForKey:@"key"];
            if ([key isEqualToString:MS12_PREF_KEY_AUTO_HIDE_SECONDS]) {
                [spec setProperty:@(idleEnabled) forKey:@"enabled"];
                break;
            }
        }
    }
    return _specifiers;
}

- (id)readPreferenceValue:(PSSpecifier *)specifier {
    if (!_cachedSettings) {
        [self loadCachedSettings];
    }
    NSString *key = [specifier propertyForKey:@"key"];
    if (key && _cachedSettings[key] != nil) {
        return _cachedSettings[key];
    }
    return [specifier propertyForKey:@"default"];
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    if (!_cachedSettings) {
        [self loadCachedSettings];
    }
    NSString *key = [specifier propertyForKey:@"key"];
    if (key && value != nil) {
        _cachedSettings[key] = value;
        _dirty = YES;
        if ([key isEqualToString:MS12_PREF_KEY_AUTO_HIDE_ON_IDLE]) {
            [self updateAutoHideSliderEnabledAnimated:NO];
        }
    }

    BOOL isSlider = (specifier.cellType == PSSliderCell) || ([specifier propertyForKey:@"min"] != nil);
    if (isSlider) {
        uint64_t gen = ++_writeGen;
        __weak MS12RootListController *weakSelf = self;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(120 * NSEC_PER_MSEC)), dispatch_get_main_queue(), ^{
            MS12RootListController *strongSelf = weakSelf;
            if (strongSelf && strongSelf->_writeGen == gen) {
                [strongSelf flushPreferencesNow];
            }
        });
    } else {
        ++_writeGen;
        [self flushPreferencesNow];
    }
}

- (void)centerCursorTapped:(PSSpecifier *)specifier {
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         CFSTR(MS12_CENTER_NOTIFY),
                                         NULL,
                                         NULL,
                                         true);
}

- (void)resetDefaultsTapped:(PSSpecifier *)specifier {
    ++_writeGen;
    _dirty = NO;
    _cachedSettings = [NSMutableDictionary dictionary];
    [[NSFileManager defaultManager] removeItemAtPath:MS12_PREFS_PLIST_PATH error:nil];
    CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(),
                                         CFSTR(MS12_PREFS_NOTIFY_NAME),
                                         NULL,
                                         NULL,
                                         true);
    [self reloadSpecifiers];
}

- (void)openGitHubTapped:(PSSpecifier *)specifier {
    NSURL *url = [NSURL URLWithString:@"https://github.com/MCPEngu/mousesupport12"];
    if (!url) return;
    [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
}

- (void)openKofiTapped:(PSSpecifier *)specifier {
    NSURL *url = [NSURL URLWithString:@"https://ko-fi.com/F0F62BEUFD"];
    if (!url) return;
    [[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
}

@end
