"""Drive synthetic PDF open, chooser sharing and SAF save/reopen on API 23."""
import re
import subprocess
import time
import xml.etree.ElementTree as ET
from pathlib import Path

out = Path('build/api23-evidence')

def adb(*args):
    return subprocess.check_output(['adb', *args])

def logs():
    return adb('logcat', '-d', '-v', 'brief', 'flutter:I', 'PDF_RECEIVER:I', '*:S').decode(errors='replace')

def until(text, seconds=150):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        if text in logs():
            print(text, flush=True)
            return
        time.sleep(1)
    snapshot('pdf-interaction-failure.png')
    print(adb('shell','dumpsys','activity','activities').decode(errors='replace')[-7000:])
    raise RuntimeError(f'Expected Android evidence not seen: {text}')

def snapshot(name):
    (out / name).write_bytes(adb('exec-out','screencap','-p'))

def ui():
    adb('shell','uiautomator','dump','/sdcard/electrician-window.xml')
    data = adb('shell','cat','/sdcard/electrician-window.xml')
    (out/'pdf-last-window.xml').write_bytes(data)
    return ET.fromstring(data)

def click(*names, package=None, capture=None):
    deadline = time.monotonic() + 90
    while time.monotonic() < deadline:
        try:
            xml = ui()
            for node in xml.iter('node'):
                if node.get('enabled') == 'false' or (package is not None and node.get('package') != package):
                    continue
                if any((node.get('text','').casefold()==n.casefold() or node.get('content-desc','').casefold()==n.casefold() or node.get('resource-id','').endswith('/'+n)) for n in names):
                    a,b,c,d=map(int,re.findall(r'\d+',node.get('bounds','')))
                    if c>a and d>b:
                        if capture:
                            snapshot(capture)
                        print('Tapping Android control', node.get('text'), node.get('resource-id'), node.get('package'), flush=True)
                        adb('shell','input','tap',str((a+c)//2),str((b+d)//2));return
        except (subprocess.CalledProcessError,ET.ParseError):
            pass
        time.sleep(1)
    snapshot('pdf-interaction-failure.png')
    raise RuntimeError(f'Android control unavailable: {names}')

until('PDF_INTERACTION OPEN')
try:
    until('PASS android.intent.action.VIEW', 8)
except RuntimeError:
    click('PDF Verification')
    click('Just once','button_once')
    until('PASS android.intent.action.VIEW', 8)
time.sleep(2)
snapshot('pdf-second-app.png')
adb('shell','input','keyevent','BACK')
until('PDF_INTERACTION SHARE')
click('PDF Verification', capture='pdf-chooser.png')
until('PASS android.intent.action.SEND')
adb('shell','input','keyevent','BACK')
until('PDF_INTERACTION SAVE')
click('Downloads', package='com.android.documentsui', capture='pdf-saf-location.png')
click('Save','menu_save', package='com.android.documentsui', capture='pdf-saf-save.png')
until('PDF_INTERACTION PICK')
# The saved PDF appears in the chosen Downloads location.
click('electrician-android-probe.pdf','electrician-android-probe', package='com.android.documentsui', capture='pdf-saf-pick.png')
until('PDF_INTERACTION SAF_BYTES_MATCH')
