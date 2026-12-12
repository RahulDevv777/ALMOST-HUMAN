#!/bin/bash
# Downloads Linphone's macOS SDK (about 190 MB, from Linphone's own site) into SDK/pkg and checks every file
# against the checksums Linphone publishes. The server is slow per connection, so each file is fetched in 24 parts at once.
set -e
cd "$(dirname "$0")"
VER=5.5.47
B=https://download.linphone.org/releases/macos/sdk/spm/novideo/linphone-sdk-swift-macos-$VER
X=https://download.linphone.org/releases/macosx/sdk/spm/novideo/linphone-sdk-swift-macos-$VER/XCFrameworks
mkdir -p SDK/pkg/Sources/linphonesw SDK/pkg/Sources/linphonexcframeworks SDK/pkg/XCF SDK/zips
cd SDK
curl -fsS -o pkg/Package.swift $B/Package.swift
curl -fsS -o pkg/LICENSE.txt $B/LICENSE.txt
for f in LinphoneSdkInfos.swift LinphoneWrapper.swift; do [ -f pkg/Sources/linphonesw/$f ] || curl -fsS -o pkg/Sources/linphonesw/$f $B/Sources/linphonesw/$f; done
curl -fsS -o pkg/Sources/linphonexcframeworks/Dummy.swift $B/Sources/linphonexcframeworks/Dummy.swift
cd zips
for n in bctoolbox-tester bctoolbox belcard belle-sip belr lime linphone mediastreamer2 msamr mscodec2 msopenh264 ortp; do
  [ -f $n.ok ] && continue
  size=$(curl -sI $X/$n.xcframework.zip | tr -d '\r' | awk 'tolower($1)=="content-length:"{print $2}')
  parts=24; step=$(( (size + parts - 1) / parts )); rm -f $n.part*
  for i in $(seq 0 $((parts-1))); do
    s=$((i*step)); e=$((s+step-1)); [ $e -ge $size ] && e=$((size-1)); [ $s -ge $size ] && continue
    ( for t in 1 2 3 4 5 6; do curl -s -r $s-$e -o $n.part$(printf %02d $i) $X/$n.xcframework.zip && [ $(stat -f%z $n.part$(printf %02d $i)) -eq $((e-s+1)) ] && break; done ) &
  done
  wait
  cat $n.part* > $n.zip && rm -f $n.part*
  want=$(grep -A3 "name: \"$n\"" ../pkg/Package.swift | grep checksum | sed 's/.*checksum: "\(.*\)".*/\1/')
  got=$(shasum -a 256 $n.zip | cut -d' ' -f1)
  if [ "$want" = "$got" ]; then touch $n.ok; unzip -q -o $n.zip -d ../pkg/XCF; echo "ok $n"; else echo "BAD CHECKSUM $n"; rm -f $n.zip; exit 1; fi
done
cd ..
python3 - <<'PY'
import re
p="pkg/Package.swift"; s=open(p).read()
s=re.sub(r'\.binaryTarget\(\s*name: "([^"]+)",\s*url: "[^"]+",\s*checksum: "[^"]+"\s*\)', r'.binaryTarget(name: "\1", path: "XCF/\1.xcframework")', s)
open(p,"w").write(s)
PY
echo "SDK ready. Now: swift build -c release"
