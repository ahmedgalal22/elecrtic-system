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

def until(text, seconds=60):
    deadline = time.monotonic() + seconds
    while time.monotonic() < deadline:
        if text in logs():
            print(text, flush=True)
            return
        time.sleep(1)
    raise RuntimeError(f'Expected Android evidence not seen: {text}')

def snapshot(name):
    (out / name).write_bytes(adb('exec-out','screencap','-p'))

def click(*names):
    deadline = time.monotonic() + 45
    while time.monotonic() < deadline:
        try:
            adb('shell','uiautomator','dump','/sdcard/electrician-window.xml')
            xml = ET.fromstring(adb('shell','cat','/sdcard/electrician-window.xml'))
            for node in xml.iter('node'):
                if any((node.get('text','').casefold()==n.casefold() or node.get('content-desc','').casefold()==n.casefold() or node.get('resource-id','').endswith('/'+n)) for n in names):
                    a,b,c,d=map(int,re.findall(r'\d+',node.get('bounds','')))
                    if c>a and d>b:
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
snapshot('pdf-second-app.png')
adb('shell','input','keyevent','BACK')
until('PDF_INTERACTION SHARE')
snapshot('pdf-chooser.png')
click('PDF Verification')
until('PASS android.intent.action.SEND')
adb('shell','input','keyevent','BACK')
until('PDF_INTERACTION SAVE')
click('Save','button1','menu_save')
until('PDF_INTERACTION PICK')
click('electrician-android-probe.pdf','electrician-android-probe')
until('PDF_INTERACTION SAF_BYTES_MATCH')
