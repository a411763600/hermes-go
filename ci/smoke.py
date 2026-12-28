"""Exercise the signed APK on an ephemeral GitHub-hosted Android emulator."""
from pathlib import Path
import json
import re
import subprocess
import time
from urllib.request import urlopen
import xml.etree.ElementTree as ET


def adb(*args):
    return subprocess.check_output(['adb', *map(str, args)], timeout=35)


def capture(name):
    Path('results', name + '.png').write_bytes(adb('exec-out', 'screencap', '-p'))


def visible():
    adb('shell', 'uiautomator', 'dump', '/sdcard/go.xml')
    raw = adb('exec-out', 'cat', '/sdcard/go.xml')
    Path('results', 'screen.xml').write_bytes(raw)
    return [e.attrib for e in ET.fromstring(raw).iter('node')]


def label(n):
    return ' '.join([n['text'], n['content-desc']]).strip()


def find(text, *, edit=False, timeout=40):
    deadline = time.monotonic() + timeout
    nodes = []
    while time.monotonic() < deadline:
        try:
            nodes = visible()
        except (ET.ParseError, subprocess.CalledProcessError):
            time.sleep(1)
            continue
        for n in nodes:
            if edit and n['class'] == 'android.widget.EditText':
                return n
            if not edit and text in label(n):
                return n
        time.sleep(1)
    print([(label(n), n['class'], n['bounds']) for n in nodes], flush=True)
    raise AssertionError('Missing ' + text)


def bounds(n):
    return list(map(int, re.findall(r'-?\d+', n['bounds'])))


def tap(n):
    x1, y1, x2, y2 = bounds(n)
    adb('shell', 'input', 'tap', (x1 + x2)//2, (y1 + y2)//2)
    time.sleep(0.7)


def enter(value):
    field = find('editor', edit=True)
    tap(field)
    adb('shell', 'input', 'text', value)
    time.sleep(1)


def stats():
    with urlopen('http://127.0.0.1:8787/health', timeout=5) as r:
        return json.load(r)


adb('shell', 'am', 'start', '-W', '-n',
    'io.github.a411763600.hermesgo.preview/com.hermesgo.hermes_go.MainActivity')
time.sleep(4)
connect = find('连接服务器')
capture('connect')
enter('http://127.0.0.1:8787')
tap(find('连接服务器'))
tap(find('继续连接'))
find('今天想做点什么')
capture('empty')
enter('hello')
# Use the trailing, filled send control on the same row as the composer.
field = find('editor', edit=True)
x1, y1, x2, y2 = bounds(field)
width = int(re.findall(r'(\d+)x\d+', adb('shell', 'wm', 'size').decode())[-1])
adb('shell', 'input', 'tap', int(width * .899), (y1 + y2)//2)
time.sleep(3)
print('After sending', stats(), flush=True)
if stats()['sends'] == 0:
    tap(find('发送', timeout=12))
find('Hermes bridge OK')
capture('chat')
tap(find('WebUI'))
time.sleep(3)
capture('webui')
print('After switching to WebUI', stats(), flush=True)
assert stats()['opened'] == 1
tap(find('回到聊天'))
time.sleep(2)
find('Hermes bridge OK')
capture('returned')
result = stats()
print('Verified', result)
assert result['loads'] >= 2
assert result['watches'] == 1 and result['sends'] == 1 and result['opened'] == 1
