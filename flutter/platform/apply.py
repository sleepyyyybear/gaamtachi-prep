#!/usr/bin/env python3
"""Applies the Android and iOS settings this app needs to the folders made by `flutter create`.

Run from the project root (the folder with pubspec.yaml):

    python3 platform/apply.py            # patch existing android/ and ios/
    python3 platform/apply.py --create   # run `flutter create` first if they are missing

It is safe to run again: every change is skipped if it is already there, and a change that
cannot be made says so and prints the lines to add by hand. Nothing outside android/ and ios/
is touched. Review the result with `git diff` before building.

Decisions you may want to change are at the top.
"""
import os
import plistlib
import re
import shutil
import subprocess
import sys

# ---- decisions ----------------------------------------------------------------------
ORG = 'com.gaamtachi'               # application id becomes ORG.gaamtachi. Change before the first store upload.
DISPLAY_NAME = 'Gaâmtachi'          # name under the launcher icon. A more neutral name is a privacy choice.
MIN_SDK = 23                        # Android 6. Needed by the encrypted storage.
DESUGAR = 'com.android.tools:desugar_jdk_libs:2.1.4'
BLOCKSTORE = 'com.google.android.gms:play-services-auth-blockstore:16.4.0'  # check the current version
IOS_MIN = '13.0'
LANGS = ['en', 'vi']
# ---------------------------------------------------------------------------------------

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.getcwd()
done, skipped, manual = [], [], []


def read(p):
    with open(p, encoding='utf-8') as f:
        return f.read()


def write(p, s):
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with open(p, 'w', encoding='utf-8') as f:
        f.write(s)


def note(ok, what, hint=None):
    if ok is True:
        done.append(what)
    elif ok is False:
        skipped.append(what)
    else:
        manual.append((what, hint))


# ---- Android ------------------------------------------------------------------------
# Must match kBackupTaskName in lib/services/background_backup.dart
BACKUP_TASK = 'gaamtachi.backup'

MANIFEST_PERMS = ['android.permission.POST_NOTIFICATIONS', 'android.permission.RECEIVE_BOOT_COMPLETED',
                  'android.permission.RECORD_AUDIO']

RECEIVERS = '''
        <!-- Reminders (flutter_local_notifications) -->
        <receiver android:exported="false" android:name="com.dexterous.flutterlocalnotifications.ScheduledNotificationReceiver" />
        <receiver android:exported="false" android:name="com.dexterous.flutterlocalnotifications.ScheduledNotificationBootReceiver">
            <intent-filter>
                <action android:name="android.intent.action.BOOT_COMPLETED" />
                <action android:name="android.intent.action.MY_PACKAGE_REPLACED" />
                <action android:name="android.intent.action.QUICKBOOT_POWERON" />
                <action android:name="com.htc.intent.action.QUICKBOOT_POWERON" />
            </intent-filter>
        </receiver>
'''

QUERIES_INTENTS = '''
        <!-- Opening the dialer (url_launcher, tel:) -->
        <intent>
            <action android:name="android.intent.action.DIAL" />
            <data android:scheme="tel" />
        </intent>
        <intent>
            <action android:name="android.intent.action.VIEW" />
            <data android:scheme="tel" />
        </intent>
'''

# Voice input (speech_to_text) needs to see the phone's speech recogniser.
QUERIES_SPEECH = '''
        <!-- Voice input (speech_to_text) -->
        <intent>
            <action android:name="android.speech.RecognitionService" />
        </intent>
'''

MIC_TEXT = ('Gaâmtachi listens only while you hold the voice screen open, to turn your words into text. '
            'Nothing is recorded or sent. / Gaâmtachi chỉ nghe khi bạn mở màn hình giọng nói, để chuyển lời nói thành chữ. '
            'Không ghi âm và không gửi đi.')


def patch_manifest(path):
    s = read(path)
    orig = s
    for perm in MANIFEST_PERMS:
        if perm not in s:
            s = re.sub(r'(<manifest[^>]*>)', r'\1\n    <uses-permission android:name="%s" />' % perm, s, count=1)
    if 'ScheduledNotificationReceiver' not in s:
        if '</application>' in s:
            s = s.replace('</application>', RECEIVERS + '    </application>', 1)
        else:
            note(None, 'notification receivers', RECEIVERS)
    if 'android:scheme="tel"' not in s:
        if '<queries>' in s:
            s = s.replace('<queries>', '<queries>' + QUERIES_INTENTS, 1)
        else:
            s = s.replace('</manifest>', '    <queries>' + QUERIES_INTENTS + '    </queries>\n</manifest>', 1)
    if 'android.speech.RecognitionService' not in s:
        s = s.replace('<queries>', '<queries>' + QUERIES_SPEECH, 1)
    app = re.search(r'<application\b', s)
    if not app:
        note(None, 'application attributes', 'android:allowBackup="false" android:localeConfig="@xml/locales_config"')
    else:
        if 'android:allowBackup' not in s:
            s = s.replace('<application', '<application\n        android:allowBackup="false"', 1)
        if 'android:localeConfig' not in s:
            s = s.replace('<application', '<application\n        android:localeConfig="@xml/locales_config"', 1)
        if re.search(r'android:label="[^"]*"', s[app.start():]):
            s = re.sub(r'(<application\b[^>]*?android:label=")[^"]*(")', r'\g<1>' + DISPLAY_NAME + r'\2', s, count=1, flags=re.S)
    if s != orig:
        write(path, s)
        note(True, 'AndroidManifest.xml: permissions, receivers, tel query, no cloud backup, languages, name')
    else:
        note(False, 'AndroidManifest.xml')


def patch_gradle(path):
    s = read(path)
    orig = s
    kts = path.endswith('.kts')
    # desugaring (needed by flutter_local_notifications)
    if 'oreLibraryDesugaring' not in s:
        flag = 'isCoreLibraryDesugaringEnabled = true' if kts else 'coreLibraryDesugaringEnabled true'
        if 'compileOptions {' in s:
            s = s.replace('compileOptions {', 'compileOptions {\n        ' + flag, 1)
        else:
            note(None, 'core library desugaring (compileOptions)', flag)
    if 'desugar_jdk_libs' not in s:
        dep = '    coreLibraryDesugaring("%s")\n' % DESUGAR if kts else "    coreLibraryDesugaring '%s'\n" % DESUGAR
        if re.search(r'^dependencies\s*\{', s, re.M):
            s = re.sub(r'^(dependencies\s*\{\n)', r'\1' + dep.replace('\\', '\\\\'), s, count=1, flags=re.M)
        else:
            s += '\ndependencies {\n' + dep + '}\n'
    # Block Store (keeps the backup key for a new Android phone)
    if 'play-services-auth-blockstore' not in s:
        dep = '    implementation("%s")\n' % BLOCKSTORE if kts else "    implementation '%s'\n" % BLOCKSTORE
        if re.search(r'^dependencies\s*\{', s, re.M):
            s = re.sub(r'^(dependencies\s*\{\n)', r'\1' + dep.replace('\\', '\\\\'), s, count=1, flags=re.M)
        else:
            s += '\ndependencies {\n' + dep + '}\n'
    # minimum Android version
    m = re.search(r'minSdk(?:Version)?(\s*=?\s*)flutter\.minSdkVersion', s)
    if m:
        expr = 'maxOf(flutter.minSdkVersion, %d)' % MIN_SDK if kts else 'Math.max(flutter.minSdkVersion, %d)' % MIN_SDK
        s = s[:m.start(1)] + m.group(1) + expr + s[m.end():]
    elif not re.search(r'minSdk(?:Version)?\s*=?\s*(\d+|maxOf|Math\.max)', s):
        note(None, 'minimum Android version', 'minSdk = %d' % MIN_SDK)
    if s != orig:
        write(path, s)
        note(True, os.path.relpath(path, ROOT) + ': desugaring and minimum Android version')
    else:
        note(False, os.path.relpath(path, ROOT))


def package_of(gradle_text, manifest_text):
    m = re.search(r'namespace\s*=?\s*["\']([\w.]+)["\']', gradle_text) or re.search(r'applicationId\s*=?\s*["\']([\w.]+)["\']', gradle_text)
    if m:
        return m.group(1)
    m = re.search(r'package="([\w.]+)"', manifest_text)
    return m.group(1) if m else None


def patch_android():
    base = os.path.join(ROOT, 'android', 'app')
    manifest = os.path.join(base, 'src', 'main', 'AndroidManifest.xml')
    gradle = next((p for p in (os.path.join(base, 'build.gradle.kts'), os.path.join(base, 'build.gradle')) if os.path.exists(p)), None)
    if not os.path.exists(manifest) or not gradle:
        note(None, 'Android files not found', 'run `flutter create --platforms=android,ios .` first, or use --create')
        return
    patch_manifest(manifest)
    patch_gradle(gradle)
    res = os.path.join(base, 'src', 'main', 'res')
    for src, dst in (('ic_stat_notify.xml', os.path.join('drawable', 'ic_stat_notify.xml')),
                     ('locales_config.xml', os.path.join('xml', 'locales_config.xml'))):
        target = os.path.join(res, dst)
        new = read(os.path.join(HERE, 'android', src))
        if os.path.exists(target) and read(target) == new:
            note(False, dst)
        else:
            write(target, new)
            note(True, 'res/' + dst.replace(os.sep, '/'))
    pkg = package_of(read(gradle), read(manifest))
    if not pkg:
        note(None, 'MainActivity.kt', 'could not find the package name; copy platform/android/MainActivity.kt.tmpl')
        return
    kdir = os.path.join(base, 'src', 'main', 'kotlin', *pkg.split('.'))
    jdir = os.path.join(base, 'src', 'main', 'java', *pkg.split('.'))
    target = os.path.join(kdir, 'MainActivity.kt')
    code = read(os.path.join(HERE, 'android', 'MainActivity.kt.tmpl')).replace('__PACKAGE__', pkg)
    # an existing MainActivity in another folder (older templates) is replaced in place
    for cand in (target, os.path.join(jdir, 'MainActivity.kt')):
        if os.path.exists(cand):
            target = cand
            break
    bs_target = os.path.join(os.path.dirname(target), 'BlockStoreChannel.kt')
    bs_code = read(os.path.join(HERE, 'android', 'BlockStoreChannel.kt.tmpl')).replace('__PACKAGE__', pkg)
    if os.path.exists(bs_target) and read(bs_target) == bs_code:
        note(False, 'BlockStoreChannel.kt')
    else:
        write(bs_target, bs_code)
        note(True, 'BlockStoreChannel.kt: keeps the backup key in Block Store')
    existing = read(target) if os.path.exists(target) else ''
    if 'gaamtachi/privacy' in existing and 'BlockStoreChannel' not in existing:
        note(None, 'MainActivity.kt', 'add this line to configureFlutterEngine, after super.configureFlutterEngine(flutterEngine):\n    BlockStoreChannel.register(this, flutterEngine.dartExecutor.binaryMessenger)')
    elif 'gaamtachi/privacy' in existing:
        note(False, 'MainActivity.kt')
    elif existing and 'FlutterActivity' not in existing:
        note(None, 'MainActivity.kt', 'has other code; merge platform/android/MainActivity.kt.tmpl by hand')
    else:
        write(target, code.replace('__PACKAGE__', pkg))
        note(True, 'MainActivity.kt: hides the app in the recent-apps list')


# ---- iOS ----------------------------------------------------------------------------
def patch_plist(path):
    with open(path, 'rb') as f:
        plist = plistlib.load(f)
    before = dict(plist)
    plist['CFBundleDisplayName'] = DISPLAY_NAME
    plist['CFBundleLocalizations'] = LANGS
    schemes = list(plist.get('LSApplicationQueriesSchemes', []))
    if 'tel' not in schemes:
        schemes.append('tel')
    plist['LSApplicationQueriesSchemes'] = schemes
    plist['NSMicrophoneUsageDescription'] = MIC_TEXT
    plist['NSSpeechRecognitionUsageDescription'] = MIC_TEXT
    modes = list(plist.get('UIBackgroundModes', []))
    for m in ('fetch', 'processing'):
        if m not in modes:
            modes.append(m)
    plist['UIBackgroundModes'] = modes
    ids = list(plist.get('BGTaskSchedulerPermittedIdentifiers', []))
    if BACKUP_TASK not in ids:
        ids.append(BACKUP_TASK)
    plist['BGTaskSchedulerPermittedIdentifiers'] = ids
    plist['UISupportedInterfaceOrientations'] = ['UIInterfaceOrientationPortrait']
    if plist != before:
        with open(path, 'wb') as f:
            plistlib.dump(plist, f)
        note(True, 'Info.plist: name, languages, tel query, microphone and speech texts, background backup, portrait')
    else:
        note(False, 'Info.plist')


DELEGATE_LINES = '''    // Reminders: show notifications through the plugin (flutter_local_notifications).
    if #available(iOS 10.0, *) {
      UNUserNotificationCenter.current().delegate = self as UNUserNotificationCenterDelegate
    }
'''


def patch_app_delegate(path):
    s = read(path)
    if 'UNUserNotificationCenter.current().delegate' in s:
        note(False, 'AppDelegate.swift')
        return
    ret = re.search(r'^(\s*)return super\.application\(application, didFinishLaunchingWithOptions: launchOptions\)', s, re.M)
    if not ret:
        note(None, 'AppDelegate.swift', 'add to application(_:didFinishLaunchingWithOptions:), before the return:\n' + DELEGATE_LINES)
        return
    s = s[:ret.start()] + DELEGATE_LINES + '\n' + s[ret.start():]
    if 'import UserNotifications' not in s:
        s = re.sub(r'^(import UIKit\n)', r'\1import UserNotifications\n', s, count=1, flags=re.M)
    write(path, s)
    note(True, 'AppDelegate.swift: notification delegate')


def patch_podfile(path):
    s = read(path)
    new = re.sub(r"^#?\s*platform :ios, '[\d.]+'", "platform :ios, '%s'" % IOS_MIN, s, count=1, flags=re.M)
    if new == s and 'platform :ios' not in s:
        new = "platform :ios, '%s'\n" % IOS_MIN + s
    if new != s:
        write(path, new)
        note(True, 'Podfile: iOS ' + IOS_MIN)
    else:
        note(False, 'Podfile')


def patch_ios():
    base = os.path.join(ROOT, 'ios')
    plist = os.path.join(base, 'Runner', 'Info.plist')
    delegate = os.path.join(base, 'Runner', 'AppDelegate.swift')
    podfile = os.path.join(base, 'Podfile')
    if not os.path.exists(plist):
        note(None, 'iOS files not found', 'run `flutter create --platforms=android,ios .` first, or use --create')
        return
    patch_plist(plist)
    ck_src = os.path.join(HERE, 'ios', 'CloudKitChannel.swift')
    ck_dst = os.path.join(base, 'Runner', 'CloudKitChannel.swift')
    if os.path.exists(ck_dst) and read(ck_dst) == read(ck_src):
        note(False, 'CloudKitChannel.swift')
    else:
        write(ck_dst, read(ck_src))
        note(None, 'CloudKitChannel.swift copied into ios/Runner. Do these in Xcode',
             '1. Add the file to the Runner target (Runner > right-click > Add Files).\n'
             '2. Signing & Capabilities: add "iCloud" with CloudKit and a container (e.g. iCloud.%s.gaamtachi), and add "Sign in with Apple".\n'
             '3. In AppDelegate.swift, in application(_:didFinishLaunchingWithOptions:) before the return, add:\n'
             '     if let c = window?.rootViewController as? FlutterViewController { CloudKitChannel.register(messenger: c.binaryMessenger) }\n'
             '4. In the CloudKit Console make record type BackupFile queryable by recordName before a release build.' % ORG)
    if os.path.exists(delegate):
        patch_app_delegate(delegate)
    else:
        note(None, 'AppDelegate.swift', DELEGATE_LINES)
    if os.path.exists(podfile):
        patch_podfile(podfile)


def main():
    if not os.path.exists(os.path.join(ROOT, 'pubspec.yaml')):
        sys.exit('Run this from the project root (the folder with pubspec.yaml).')
    if '--create' in sys.argv and not (os.path.isdir(os.path.join(ROOT, 'android')) and os.path.isdir(os.path.join(ROOT, 'ios'))):
        if not shutil.which('flutter'):
            sys.exit('flutter is not on PATH.')
        subprocess.check_call(['flutter', 'create', '--project-name', 'gaamtachi', '--org', ORG,
                               '--platforms', 'android,ios', '.'])
    patch_android()
    patch_ios()
    print('\nChanged:')
    for d in done:
        print('  +', d)
    print('Already in place:')
    for d in skipped:
        print('  =', d)
    if manual:
        print('\nDo by hand:')
        for what, hint in manual:
            print('  !', what)
            if hint:
                print('     ' + hint.replace('\n', '\n     '))
    sys.exit(1 if manual else 0)


if __name__ == '__main__':
    main()
