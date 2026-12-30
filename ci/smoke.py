"""Exercise the signed APK on an ephemeral GitHub-hosted Android emulator."""
from pathlib import Path
import json
import re
import subprocess
import time
import xml.etree.ElementTree as ET

from fixture import serving

APP = 'io.github.a411763600.hermesgo.preview'


def adb(*args):
    return subprocess.check_output(['adb', *map(str, args)], timeout=35)


def capture(name):
    Path('results', name + '.png').write_bytes(adb('exec-out', 'screencap', '-p'))


def visible():
    adb('shell', 'uiautomator', 'dump', '/sdcard/go.xml')
    raw = adb('exec-out', 'cat', '/sdcard/go.xml')
    return [e.attrib for e in ET.fromstring(raw).iter('node') if e.get('package') == APP]


def label(n):
    return ' '.join([n['text'], n['content-desc']]).strip()


def find(text, *, edit=False, exact=False, scroll=False, timeout=40):
    deadline = time.monotonic() + timeout
    nodes = []
    swipes = 0
    while time.monotonic() < deadline:
        try:
            nodes = visible()
        except (ET.ParseError, subprocess.CalledProcessError):
            time.sleep(1)
            continue
        for n in nodes:
            if edit and n['class'] == 'android.widget.EditText':
                return n
            if not edit and (label(n) == text if exact else text in label(n)):
                return n
        if scroll and nodes and swipes < 2:
            # The certificate screen can scroll independently on 360 x 640.
            w, h = size()
            adb('shell', 'input', 'swipe', w//2, h*3//4, w//2, h//3, 380)
            swipes += 1
        time.sleep(1)
    print([(label(n), n['class'], n['bounds']) for n in nodes
           if n['class'] != 'android.widget.EditText'], flush=True)
    raise AssertionError('Missing ' + text)


def bounds(n):
    return list(map(int, re.findall(r'-?\d+', n['bounds'])))


def size():
    return tuple(map(int, re.findall(r'(\d+)x(\d+)', adb('shell', 'wm', 'size').decode())[-1]))


def tap(n):
    x1, y1, x2, y2 = bounds(n)
    adb('shell', 'input', 'tap', (x1 + x2)//2, (y1 + y2)//2)
    time.sleep(0.7)


def hide_keyboard():
    # Avoid a stray BACK dismissing the whole route on a hardware-keyboard AVD.
    status = adb('shell', 'dumpsys', 'input_method')
    if re.search(rb'\b(?:mInputShown|isInputViewShown)=true\b', status):
        adb('shell', 'input', 'keyevent', 'KEYCODE_BACK')
        time.sleep(0.7)


def enter(value, *, scroll=False):
    field = find('editor', edit=True, scroll=scroll)
    tap(field)
    # Wait for Android to finish showing the IME. A burst of key events during
    # the resize can leave only the scheme in the address field on a cold AVD.
    time.sleep(1.5)
    for attempt in range(3):
        if attempt:
            tap(field)
            adb('shell', 'input', 'keycombination', 'KEYCODE_CTRL_LEFT', 'KEYCODE_A')
            adb('shell', 'input', 'keyevent', 'KEYCODE_DEL')
        for offset in range(0, len(value), 8):
            adb('shell', 'input', 'text', value[offset:offset+8])
            time.sleep(0.15)
        time.sleep(0.8)
        field = find('editor', edit=True)
        # Check public fixture input only. Do not read or log a login value.
        if field.get('password') == 'true' or value in label(field):
            break
    else:
        raise AssertionError('Android did not receive all fixture keystrokes')
    hide_keyboard()


def launch():
    adb('shell', 'am', 'start', '-W', '-n', APP + '/com.hermesgo.hermes_go.MainActivity')
    time.sleep(4)
    find('连接服务器')


def chat(server, prefix=''):
    find('今天想做点什么')
    capture(prefix + 'empty')
    def record():
        w, _ = size()
        _, top, _, bottom = bounds(find('editor', edit=True))
        adb('shell','input','tap',int(w*.765),(top+bottom)//2)
        if prefix:
            for _ in range(6):
                visible()
                tree = ET.fromstring(adb('exec-out','cat','/sdcard/go.xml'))
                grant = next((n.attrib for n in tree.iter('node') if
                    n.get('resource-id','').endswith(':id/permission_allow_foreground_only_button')
                    and 'permissioncontroller' in n.get('package','')), None)
                if grant:
                    capture('permission')
                    tap(grant)
                    break
                time.sleep(.5)
        _, top, _, bottom = bounds(find('正在录音',timeout=20))
        return w, (top+bottom)//2
    if not prefix:
        w, y = record()
        adb('shell','input','tap',int(w*.11),y)
        find('今天想做点什么')
        assert server.voices == 0
    w, y = record()
    time.sleep(2)
    capture(prefix+'voice')
    if prefix:
        tap(find('识别后自动发送'))
        time.sleep(1)
    adb('shell','input','tap',int(w*.89),y)
    if not prefix:
        tap(find('重试识别'))
        find('检查 Login 方法')
        hide_keyboard()
        capture('voice-text')
        assert server.voices == 2 and server.stats()['sends'] == 0
    else:
        find('Hermes bridge OK')
        assert server.voices == 1 and server.stats()['sends'] == 1
    # Use the trailing, filled send control on the same row as the composer.
    _, top, _, bottom = bounds(find('editor', edit=True))
    width, _ = size()
    if not prefix:
        adb('shell', 'input', 'tap', int(width * .899), (top + bottom)//2)
    time.sleep(3)
    print('After sending', server.stats())
    if server.stats()['sends'] == 0:
        tap(find('发送', timeout=12))
    hide_keyboard()
    if not prefix:
        tap(find('3 步', timeout=25))
        find('读取文件')
        capture('live-tools')
    find('Hermes bridge OK')
    def timeline_header():
        try:
            return find('执行记录', timeout=5)
        except AssertionError:
            w, h = size()
            adb('shell','input','swipe',w//2,h//3,w//2,h*4//5,400)
            return find('执行记录')
    tap(timeline_header())
    tap(find('执行命令', scroll=True))
    find('/workspace/demo', scroll=True)
    capture(prefix+'tools')
    tap(timeline_header())
    find('累计 1,500 Token')
    preview = find('全屏查看图片', timeout=50)
    time.sleep(1)
    capture(prefix + 'chat')
    tap(preview)
    find('关闭图片')
    time.sleep(1)
    capture(prefix + 'full')
    adb('shell', 'input', 'keyevent', 'KEYCODE_BACK')
    find('Hermes bridge OK')
    find('全屏查看图片')
    result = server.stats()
    assert result['snapshots'] == result['images'] == 1, result
    assert result['watches'] == result['sends'] == 1, result
    assert result['loads'] >= 1, result


def webview(server):
    launch()
    capture('connect')
    enter('http://127.0.0.1:8787')
    tap(find('连接服务器'))
    tap(find('继续连接'))
    chat(server)
    w, h = size()
    adb('shell', 'input', 'tap', w//12, int(w*.15))
    find('生成中')
    capture('running')
    tap(find('使用统计'))
    find('每日 Token')
    capture('stats')
    tap(find('7 天'))
    find('每日 Token')
    time.sleep(1)
    capture('week')
    adb('shell', 'input', 'swipe', w//2, h*4//5, w//2, h//4, 500)
    find('模型用量排行', scroll=True)
    capture('ranking')
    adb('shell', 'input', 'keyevent', 'KEYCODE_BACK')
    find('Hermes bridge OK')
    tap(find('WebUI'))
    time.sleep(3)
    capture('webui')
    print('After switching to WebUI', server.stats())
    assert server.stats()['opened'] == 1
    tap(find('回到聊天'))
    time.sleep(2)
    find('Hermes bridge OK')
    capture('returned')
    result = server.stats()
    print('Verified WebView', result)
    assert result['loads'] >= 2
    assert result['watches'] == result['sends'] == result['opened'] == 1
    return result


def review_certificate(server, *, changed=False):
    title = '服务器证书已更换' if changed else '核对服务器证书'
    action = '信任新证书并继续' if changed else '信任此证书并继续'
    find(title)
    capture('tls-changed' if changed else 'tls-certificate')
    # Flutter may expose the four fingerprint lines as one accessibility
    # label or four adjacent nodes. Match all 32 bytes to the fixture's own
    # certificate before allowing the test to approve anything.
    deadline = time.monotonic() + 20
    while time.monotonic() < deadline:
        try:
            nodes = visible()
        except (ET.ParseError, subprocess.CalledProcessError):
            time.sleep(1)
            continue
        if any(title in label(n) for n in nodes):
            assert not any(n['class'] == 'android.widget.EditText' for n in nodes), \
                'Certificate review must not ask for a password or fingerprint'
            displayed = ' '.join(label(n) for n in nodes)
            compact = re.sub(r'[:\s\u200b-\u200f]', '', displayed)
            if server.fingerprint.upper() in compact.upper():
                break
        time.sleep(1)
    else:
        raise AssertionError('Certificate screen did not show the full fixture SHA-256')
    if not changed:
        find('从文件导入证书', scroll=True)
    return find(action, scroll=True)


def private_chat(server):
    # Start the second case independently without carrying over the HTTP cookie.
    adb('shell', 'pm', 'clear', APP)
    adb('shell', 'wm', 'size', '720x1280')
    adb('shell', 'wm', 'density', 320)
    launch()
    enter('https://127.0.0.1:8788')
    tap(find('连接服务器', scroll=True))
    trust = review_certificate(server)
    pending = server.stats()
    assert pending['logins'] == pending['auth_checks'] == 0, pending
    tap(trust)
    find('登录 Hermes WebUI')
    capture('tls-login')
    before_password = server.stats()
    assert before_password['auth_checks'] == 1 and before_password['logins'] == 0, before_password
    tap(find('下次自动登录', scroll=True))
    capture('tls-opt-in')
    enter(server.password, scroll=True)
    tap(find('登录', exact=True, scroll=True))
    find('今天想做点什么')
    tap(find('Standard'))
    find('Live Model', scroll=True)
    capture('models')
    tap(find('Extended'))
    time.sleep(2)
    find('Extended')
    chat(server, 'tls-')
    result = server.stats()
    assert result['logins'] == 1 and result['writes'] == 2, result
    assert result['opened'] == 0, result

    hide_keyboard()
    tap(find('累计 1,500 Token'))
    find('会话用量')
    find('1,234')
    find('266')
    capture('usage')
    adb('shell', 'input', 'keyevent', 'KEYCODE_BACK')
    time.sleep(1)
    tap(find('Extended'))
    tap(find('Live Model', scroll=True))
    time.sleep(2)
    find('Live Model')
    assert server.model == 'live' and server.stats()['writes'] == 3

    # One press keeps this activity and session, two presses background it.
    adb('shell', 'input', 'keyevent', 'KEYCODE_BACK')
    time.sleep(.4)
    capture('back-hint')
    find('Hermes bridge OK')
    time.sleep(2.2)
    adb('shell', 'input', 'keyevent', 'KEYCODE_BACK')
    time.sleep(.35)
    adb('shell', 'input', 'keyevent', 'KEYCODE_BACK')
    time.sleep(2)
    assert not visible(), 'Chat stayed in the foreground after double back'
    adb('shell', 'am', 'start', '-W', '-n', APP + '/com.hermesgo.hermes_go.MainActivity')
    find('Hermes bridge OK')
    find('累计 1,500 Token')
    assert server.stats()['logins'] == 1
    find('全屏查看图片')
    capture('resumed')

    # A cold start verifies the certificate before using the opt-in login.
    adb('shell', 'am', 'force-stop', APP)
    adb('shell', 'am', 'start', '-W', '-n', APP + '/com.hermesgo.hermes_go.MainActivity')
    find('今天想做点什么')
    find('Live Model')
    capture('auto-login')
    second = server.stats()
    assert second['logins'] == 2 and second['auth_checks'] == 2, second
    assert second['sends'] == 1 and second['watches'] == 1, second

    # A replacement certificate at the same host and port must interrupt login.
    adb('shell', 'am', 'force-stop', APP)
    previous = server.fingerprint
    server.rotate_certificate()
    assert server.fingerprint != previous
    adb('shell', 'am', 'start', '-W', '-n', APP + '/com.hermesgo.hermes_go.MainActivity')
    review_certificate(server, changed=True)
    assert server.stats() == second, server.stats()
    print('Verified pinned HTTPS, re-login and certificate rotation', second)
    return second


if __name__ == '__main__':
    Path('results').mkdir(exist_ok=True)
    adb('shell', 'am', 'start', '-W', '-a', 'android.settings.APPLICATION_DETAILS_SETTINGS',
        '-d', 'package:' + APP)
    time.sleep(8)
    capture('installed')
    adb('shell', 'input', 'keyevent', 'KEYCODE_HOME')
    adb('shell', 'pm', 'grant', APP, 'android.permission.RECORD_AUDIO')
    with serving(8787) as plain, serving(8788, secure=True) as secure:
        results = {'webview': webview(plain), 'pinned': private_chat(secure)}
        Path('results', 'counts.json').write_text(json.dumps(results, indent=2))
