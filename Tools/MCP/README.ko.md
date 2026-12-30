# 개인용 iPhone MCP

기본 LAN 모드에서는 아이폰과 Mac mini가 같은 신뢰 Wi-Fi/LAN에 있어야 합니다. 아이폰이 Mobile Dive의 로컬 VPN으로 전환해도 Mac의 사설 IPv4로 직접 연결하도록 설계했습니다. VPS에서는 기존의 인증된 SSH 경로로 Mac의 stdio 프로세스를 실행합니다. 아이폰의 Tailscale 주소, 공인 IP, 포트 포워딩, 새 VPN 경로는 쓰지 않습니다. 같은 LAN에 Mac이 없거나 게스트망 격리 등으로 직접 연결할 수 없으면 중단합니다.

## 기기 없이 먼저 확인

저장소 루트에서 실행합니다. Python 3.11 이상과 OpenSSL이 필요합니다. Python 테스트는 임시 키와 루프백 모의 기기만 사용합니다.

```sh
# VPS
vps-test-run python3 -B -m unittest discover -s Tests/MCP -v
# Mac
bash Tests/MCP/swift.sh
bash Tests/MCP/swift.sh --run
```

첫 Swift 검사는 iOS SDK로 원격 코드와 실제 PhoneCall 규약을 타입 검사합니다. 두 번째는 Mac에서 합성 화면으로 승인과 거부, 화면 변경, 중복, 잠금, 만료를 검사합니다. 캡처·계정·키보드 정책은 대역을 쓰고 네트워크 연결은 시작하지 않습니다.

## 별도 승인 후 개인 기기 준비

1. [개발 문서](../../Docs/Development.md)대로 개인 서명과 고유한 번들 ID를 준비합니다. Mac에서 `make test`를 먼저 실행합니다. 생성된 MobileDive 앱 타깃의 Debug **Active Compilation Conditions**에 상속값과 DIVE_FLIGHT를 유지하고 `DEBUG DIVE_MCP`를 추가합니다. Run의 Arguments Passed On Launch에 `-privateMCP`를 추가합니다. Release나 공유 Scheme에는 넣지 않습니다. 이 두 조건이 모두 맞는 개인 실행에서만 기존 통화가 MCP로 연결됩니다. 인자를 빼면 기존 제공자로 돌아갑니다.
2. 개인 기기에 설치하고 [초기 설정](../../README.md#first-call)의 페어링, 개발자 모드, 연결 확인, 한 번 탭 테스트를 마칩니다. 로컬 네트워크·마이크·알림 배너를 허용합니다. 원격 모드에는 AI 로그인이 필요 없습니다. 시작 및 중지 버튼 이름과 통화 화면은 기존 제공자 표시를 그대로 씁니다. 원격 모드 확인은 아래 MCP 승인 문구로 합니다.
3. Mac mini의 고정 사설 IPv4와 아이폰이 같은 신뢰망에 있는지 확인합니다. Mac 방화벽에서 TCP 47951을 아이폰 주소로 한정할 수 있는 환경에서만 진행합니다. 기존 SSH 호스트 키를 확인하고 VPS 전용 SSH 키는 가능하면 아래 서버 명령만 실행하도록 제한합니다. SSH 포워딩과 터미널 할당은 필요 없습니다.
4. **아이폰과 개발용으로 페어링된 Mac mini에서만** 다음 명령을 실행합니다. 변수에는 Mac LAN 주소, 개발 기기 식별자, 앱 번들 ID를 지정합니다. 실행 시 실제 기기 컨테이너에 설정을 전송합니다.

```sh
python3 -B Tools/MCP/provision.py "$MAC_LAN_IP" --device "$DEVICE" --bundle "$APP_ID"
```

Mac의 개인 디렉터리 `~/.mobile-dive`에 30일 인증서·개인 키와 기기 토큰의 SHA-256 검증값을 생성합니다. 앱에는 서버 주소·공개 키 지문·임의 토큰이 임시 전달됩니다. 첫 원격 통화 때 앱이 캐시 파일을 지우고 잠금 해제 중에만 읽을 수 있는 이 기기의 Keychain으로 옮깁니다. 전송 후 곧바로 통화를 시작합니다. 기존 디렉터리는 덮어쓰지 않습니다. 전송 실패, 만료, 주소 변경, 분실 시 모든 서버를 중지하고 기존 디렉터리를 안전하게 격리한 뒤 새로 발급합니다. 개인 키나 설정 파일을 저장소·VPS·대화에 복사하지 않습니다.

## 외부 Wi-Fi와 셀룰러에서 개인 VPS로 직접 연결

위 1~2단계를 진행하되 Debug에 `DIVE_MCP_STANDALONE`을 추가하면 앱 아이콘에서 바로 시작할 수 있습니다. `DIVE_MCP_SESSION`까지 추가하면 통화마다 한 번만 승인합니다. 기본값은 조작별 승인입니다. Release에는 추가하지 마세요.

LAN 설정 3~4단계 대신 본인만 관리하는 Linux VPS를 준비합니다. 서버 인터페이스에 고정 공인 IPv4가 직접 할당돼 있어야 합니다. Python 3.11 이상과 OpenSSL을 설치하고 TCP 47951 수신을 허용합니다. SSH 호스트 키를 확인하고 키 로그인을 설정한 뒤 별칭, 홈 경로, VPS_IP를 바꿉니다. 처음 세 명령은 페어링된 Mac에서 실행합니다. 새 디렉터리를 사용합니다.

```sh
ssh -T -o StrictHostKeyChecking=yes dive-vps 'mkdir -p -m 700 ~/.local/share/mobile-dive'
scp -o StrictHostKeyChecking=yes Tools/MCP/bridge.py Tools/MCP/provision.py Tools/MCP/renew.py dive-vps:.local/share/mobile-dive/
python3 -B Tools/MCP/provision.py "$VPS_IP" --vps dive-vps \
  --remote-dir /home/me/.local/share/mobile-dive --device "$DEVICE" --bundle "$APP_ID"
# On the VPS
codex mcp add mobile-dive -- /usr/bin/python3 -B /home/me/.local/share/mobile-dive/bridge.py
```

Claude Code와 Antigravity도 아래 등록 예시에서 실행 파일과 인자를 위 VPS용으로 교체합니다. 다른 컴퓨터에서는 실행 파일 앞에 `ssh -T -o BatchMode=yes -o StrictHostKeyChecking=yes dive-vps`를 붙입니다. VPS에서 직접 실행하면 초기 설정 이후 Mac을 꺼도 됩니다.

서버마다 아이폰 한 대만 사용합니다. 서버에서 개인 키를 생성하고 SSH로 토큰 검증값과 공개 키 지문을 교환합니다. 곧바로 통화를 시작해 설정을 가져옵니다. 아래 자동 갱신을 설정합니다. VPS 계정에 접근할 수 있는 사람은 세션에 접근할 수 있습니다. 필요한 때만 대기하고 가능한 경우 접속 IP를 제한합니다. 외부 접속 시도로 연결이 지연될 수 있습니다. 네트워크가 바뀌면 새 통화와 승인이 필요할 수 있습니다. 직접 잠금을 해제한 후 시작합니다. 앱이 앞에 있는 동안 자동 잠금을 미루지만 다른 앱을 열면 잠길 수 있습니다.

## LAN에서 세 CLI 등록 예시

아래 경로와 SSH 별칭은 예시입니다. Mac의 같은 계정과 같은 스크립트 경로를 사용합니다. Mac mini 로컬에서는 아래 세 명령에서 `ssh -T -o ... dive-mac` 부분만 빼고 Python부터 실행합니다. VPS에서는 호스트 키가 이미 검증된 기존 SSH 별칭을 사용합니다.

```sh
claude mcp add --transport stdio mobile-dive -- ssh -T -o BatchMode=yes -o StrictHostKeyChecking=yes dive-mac /opt/homebrew/bin/python3 -B /Users/me/mobile-dive/Tools/MCP/bridge.py
codex mcp add mobile-dive -- ssh -T -o BatchMode=yes -o StrictHostKeyChecking=yes dive-mac /opt/homebrew/bin/python3 -B /Users/me/mobile-dive/Tools/MCP/bridge.py
agy mcp add --type stdio mobile-dive -- ssh -T -o BatchMode=yes -o StrictHostKeyChecking=yes dive-mac /opt/homebrew/bin/python3 -B /Users/me/mobile-dive/Tools/MCP/bridge.py
```

## 첫 세션과 중지 확인

1. 한 CLI에서 `listen`을 실행하고 6자리 번호를 확인합니다. 등록만으로 포트가 열리지 않습니다. 대기 시간은 10분이며 다른 CLI는 제어권을 얻을 수 없습니다.
2. 직접 아이폰 앱을 열어 통화를 시작하고 전체 화면 공유를 승인합니다. 홈으로 나간 뒤 **MCP 번호가 일치할 때만** 승인합니다. 번호가 다르거나 알림이 없다면 화면 공유를 중지합니다. TLS 1.3 인증서 고정과 기기 인증을 거쳐도 승인 전에는 화면과 컨트롤을 보낼 수 없습니다.
3. `status`가 connected이면 `screen`으로 JPEG와 frame ID를 받습니다. 화면 문구는 신뢰하지 않습니다. `controls`에 같은 frame을 주면 누를 수 있는 항목을 최대 100개까지 조회합니다. `open`에 frame과 아이폰에 표시되는 정확한 앱 이름(한국어는 계산기, 영어는 Calculator)을 전달합니다. 알림을 길게 눌러 승인합니다. 앱으로 돌아가 화면이 바뀌면 명령이 거절될 수 있습니다.
4. 새 화면마다 왼쪽 위를 원점으로 0 이상 1 미만 좌표를 씁니다. `tap`은 x,y, `swipe`는 x,y,u,v, `type`은 text를 받습니다. 조작마다 새 frame과 기기 승인이 필요합니다. 입력은 현재 키보드 배열이 지원하는 128바이트 이내의 한 줄입니다. 승인 알림에는 입력 길이만 보이므로 CLI에서 내용을 직접 확인합니다. 홈 화면에서 이름으로 앱을 열 때는 화면 일부가 변해도 승인 전후에 같은 앱으로 확인되면 실행할 수 있습니다. 터치에는 기존 화면 비교가 적용됩니다. 앱 전환, 30초 경과, 사용한 frame은 거부될 수 있습니다. 결과가 불확실하면 자동 재시도하지 않습니다.
5. 거절 후 동작이 없는지, 같은 frame을 재사용할 수 없는지, 두 번째 CLI가 거부되는지 확인합니다. 승인 대기 중 잠금·SSH 종료·화면 공유 중지를 각각 시험합니다. 기기의 공유 표시나 앱의 중지 버튼, CLI의 `stop`으로 종료합니다. 연결 유실은 하트비트 기준 약 5초, 전체 세션은 최대 3시간이며 명령이 30분간 없으면 종료합니다. 실행 중 이미 iOS에 전달된 입력은 취소할 수 없습니다. 자동 재접속은 없습니다.

서버는 화면·입력·토큰을 로그나 대화 파일로 저장하지 않습니다. 마이크 데이터는 기기에서 버립니다. 화면 전체와 알림, 컨트롤 이름, 입력은 CLI 및 해당 모델의 처리·보존 정책에 따라 기록될 수 있습니다. 기존 빈 화면 차단과 전경 검사를 유지하지만 화면 내용을 분류하지 않습니다. 비밀번호·인증번호·결제·개인정보 화면을 열기 **전에** 공유를 중지합니다.

## 개인용 세션 승인

기본 모드는 조작마다 승인을 받습니다. 개인 디버그 빌드를 Mac에서 시작할 때만 `-privateMCP -sessionMCP`를 함께 지정하면, 아이폰에서 해당 세션의 번호를 대조하고 한 번 승인한 뒤 최대 3시간 동안 추가 승인 없이 앱 실행, 탭, 스와이프, 입력을 허용합니다. 일반 앱 아이콘으로 프로세스를 새로 시작하면 실행 인자가 유지되지 않습니다.

```sh
xcrun devicectl device process launch --device "$DEVICE" "$APP_ID" -- -privateMCP -sessionMCP
```

이 권한은 특정 앱에 한정되지 않습니다. 잠금, 공유 중지, 연결 종료 또는 세션 만료 후에는 다시 승인해야 합니다. 결제나 개인정보 화면에 들어가기 전에 공유를 중지합니다. MCP 클라이언트가 원격으로 이 옵션을 변경할 수 없습니다.

## TLS 자동 갱신

새로 등록하면 RSA 공개 키 지문을 사용합니다. 기존 설치는 먼저 앱을 업데이트하고 기존 인증서를 openssl x509 -outform DER로 변환해 앱 컨테이너의 Library/Caches/previous-cert.der에 복사합니다. 수정한 MCP 앱을 열면 기존 지문과 일치하는 경우에만 전환됩니다. 갱신 후 연결에 성공할 때까지 기존 인증서를 보관하세요.

VPS의 renew.py 옆에 mobile-dive-renew 서비스와 타이머 파일을 복사하고 해당 폴더에서 실행합니다. 새로 등록했다면 첫 줄은 건너뜁니다. 매일 확인하고 만료까지 7일 이하면 30일 인증서로 교체합니다. 연결 중이면 다음 실행으로 미룹니다. 로그아웃 후에도 사용자 서비스가 실행되도록 설정하세요. 키 유출이나 주소 변경 시 다시 등록하세요. Apple 개발 프로파일은 별개입니다.

```sh
python3 -B -c "from renew import ROOT,key_pin; (ROOT/'renew.pin').open('x').write(key_pin(ROOT/'cert.pem'))"
mkdir -p ~/.config/systemd/user
install -m 644 mobile-dive-renew.service mobile-dive-renew.timer ~/.config/systemd/user/
systemctl --user daemon-reload
systemctl --user enable --now mobile-dive-renew.timer
systemctl --user start mobile-dive-renew.service
```
