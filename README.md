# Def Jam: Fight for NY บน iOS

พอร์ต [DefJamFFNY-recomp](https://github.com/vyanhursky/DefJamFFNY-recomp) (เกม Xbox รุ่น USA ที่แปลงเป็นโค้ดเนทีฟ) ลง iPhone และ iPad ที่ใช้ iOS 15 ขึ้นไป
ใน repo นี้ไม่มีไฟล์หรือโค้ดของเกม ต้องใช้เกมของคุณเอง **สถานะ: ยังไม่เคยรันบนเครื่องจริง**

An iOS port of DefJamFFNY-recomp. No game files or game code are in this repository. Not yet run on a device.

## บิลด์ไฟล์ IPA

1. ใส่ `default.xbe` (รุ่น USA) ใน release ชื่อ `game-files` ของ repo ส่วนตัว `defjam-build`
2. ตั้ง secret `RELEASE_TOKEN` ใน repo นี้ เป็น token ที่อ่านและเขียน Contents ของ `defjam-build` ได้
3. Actions → Build IPA → Run workflow แล้วรับไฟล์ `DefJam.ipa` จาก Releases ของ `defjam-build` (ยังไม่เซ็น ต้องเซ็นเองตอนติดตั้ง)

IPA มีโค้ดที่แปลงมาจากเกม จึงใช้เองเท่านั้น ห้ามแจก

## เปิดเกมครั้งแรก

แอปจะให้เลือกไฟล์ ISO ของแผ่นเกม แล้วแตกไฟล์ประมาณ 3 GB ลงเครื่อง เซฟ การตั้งค่า และ log อยู่ในโฟลเดอร์ Def Jam ในแอปไฟล์
ปุ่มเฟืองด้านบนเปิดหน้าตั้งค่า และปุ่มบนจอจะซ่อนเองเมื่อต่อจอย

## Layout

- `overlay/`: new files copied over the upstream source (`src/ios`: setup screen, touch pad, disc unpacker)
- `patches/`: changes to the game's host code and to the xboxrecomp runtime
- `build/`: pinned versions and build steps; `tests/`: simulator checks that need no game
