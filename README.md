# Marauders

แอป iOS สไตล์สั้น ๆ แบบ TikTok: **ฟีดวิดีโอแนวตั้ง**, **อัปโหลดคลิป**, metadata ใน **Neon (Postgres)**, ไฟล์วิดีโอใน **Cloudflare R2**, API บน **Cloudflare Workers**

โปรเจกต์ portfolio สำหรับสมัครงาน — เน้น full-stack บน cloud จริง ไม่ใช่ mock ในเครื่องอย่างเดียว

## Features

| ส่วน | รายละเอียด |
|------|------------|
| **ฟีด** | เลื่อนแนวตั้งเต็มจอ (paging), เล่นเฉพาะคลิปที่อยู่กลางจอ |
| **แผนที่** | หมุดคลิปบนแผนที่ + Near Me; กรองเฉพาะโพสต์ของคนประเทศที่เลือก |
| **อัปโหลด** | เลือกวิดีโอจากคลัง → เติมตำแหน่งจาก metadata ของวีดีโอให้อัตโนมัติ (ISO 6709) หรือปักหมุดเอง → ตรวจเสียงในคลิปบนเครื่อง (SoundAnalysis, เป็นข้อมูลประกอบ ไม่บล็อกการอัปโหลด) → ส่ง multipart ไป API → โผล่บนฟีด; หนึ่งโพสต์เป็นรูป 1 ถึง 10 รูปแทนวิดีโอก็ได้ (เลือกอย่างใดอย่างหนึ่งต่อโพสต์ ผสมกันไม่ได้): เลือกรูปจากคลังเรียงตามลำดับที่เลือก แล้วแอปทำแต่ละรูปเป็นไฟล์ JPEG ใหม่บนเครื่อง (ด้านยาวไม่เกิน 2048 px ไม่ขยายรูปที่เล็กกว่านั้น หมุนให้ตั้งตรง และไม่เขียน EXIF หรือพิกัด GPS ของรูปเดิมลงไฟล์) เติมตำแหน่งให้จากรูปแรกที่มีพิกัดเฉพาะเมื่อช่องตำแหน่งยังว่าง (แก้เองได้) รูปที่อ่านไม่ได้จะถูกข้ามและแอปบอก แล้วส่งทั้งโพสต์เป็นคำขอเดียวด้วยตัวอัปโหลดเบื้องหลังตัวเดิม — **สถานะตอนเขียน (2026-12-11): สองรอบแรก (Worker กับแอปที่แสดงโพสต์รูป) merge เข้า `main` ในเครื่องแล้ว (`03aba05`, `179bdf8`) ส่วนรอบที่แอปอัปโหลดรูปอยู่บน branch `worktree-photo-posts-uploads` ยังไม่ merge; ยังไม่ push งานโพสต์รูปนี้เลย ยังไม่ได้รัน migration 028 บน production ยังไม่ได้ deploy Worker ที่รับรูป และยังไม่มี TestFlight build; ยังไม่ได้ตรวจบน iPhone จริง** ดู [ADR-020](docs/adr/020-photo-posts.md) |
| **โปรไฟล์** | โปรไฟล์ของตัวเอง (เปลี่ยนรูป/`@handle`, ลบคลิป, สวิตช์ "พร้อมมีเพศสัมพันธ์" ที่ปิดอยู่จนกว่าเจ้าของจะเปิดเอง) และโปรไฟล์สาธารณะของคนอื่นต่อ `@handle` (เห็นบรรทัด "พร้อมมีเพศสัมพันธ์" ถ้าเจ้าของเปิดไว้ รวมถึงคนที่ยังไม่ล็อกอิน) — **สถานะตอนเขียน (2026-12-10): commit `c70d4fe` อยู่ใน `main` ในเครื่องแล้วแต่ยังไม่ push และยังไม่มี TestFlight build; รัน migration 027 บน production แล้ว (08:34 น.) และ deploy Worker ที่รับและส่ง `readyForSex` แล้วในวันเดียวกัน (version `828f0db3`, ย้อนกลับไป `fdbe6fa8` ได้ แต่การย้อนกลับไม่ยกเลิก migration) ตอนนี้จึงมีแต่การ Run `main` จาก Xcode ที่เห็นและเปิดสวิตช์ได้; ลำดับ deploy กับสิ่งที่ยังไม่ได้ตรวจดูหัวข้อสถานะของสวิตช์นี้ด้านล่าง** |
| **ความคิดเห็น** | **ซ่อนอยู่ในแอปตอนนี้** (ฟีดไม่มีปุ่ม Comments; โค้ด, route ของ Worker และข้อมูลยังอยู่ ส่วน UI test ยังเปิดปุ่มไว้ สวิตช์คือ `AppRuntimeConfiguration.showsComments`) — เมื่อเปิด: อ่าน / เขียน / ลบความคิดเห็นใต้คลิปจากชีตที่เปิดด้วยปุ่ม Comments บน rail ของฟีด ผู้เยี่ยมชมอ่านได้ ต้องล็อกอินก่อนเขียน |
| **ไลก์** | ปุ่มสายฟ้าบน rail ของฟีดกดถูกใจ / เลิกถูกใจคลิป พร้อมจำนวนไลก์ หรือแตะคลิปสองครั้งเพื่อไลก์พร้อมสายฟ้าเด้งแบบ TikTok ผู้เยี่ยมชมเห็นจำนวนแต่ต้องล็อกอินก่อนกด |
| **รายงานและบล็อก** | ปุ่ม More บน rail ของฟีด (**ซ่อนอยู่ในแอปตอนนี้** เช่นเดียวกับความคิดเห็น: สวิตช์คือ `AppRuntimeConfiguration.showsMore` UI test เปิดด้วย `UITEST_SHOW_MORE` ในแอปจริงจึงเหลือเฉพาะ "…" ในโปรไฟล์ของคนอื่นกับในเพลเยอร์เต็มจอ), ปุ่ม "…" ที่ความคิดเห็นของคนอื่น, ในโปรไฟล์ของคนอื่น และในเพลเยอร์เต็มจอของคลิปคนอื่น (ผู้เยี่ยมชมแตะแล้วถูกพาไป sign in): **รายงาน** คลิป / ความคิดเห็น / คน (เลือกเหตุผลหนึ่งในเจ็ด เขียนหมายเหตุได้ไม่เกิน 300 ตัวอักษร และมีสวิตช์ "Also block") — คลิปหรือความคิดเห็นที่รายงานหายไปจากหน้าจอของผู้รายงานทันทีที่ Worker รับรายงาน ส่วนเจ้าของแอปดูรายงานแล้วลบหรือแบนด้วย `npm run reports` — และ **บล็อก** คน (ต่างฝ่ายต่างไม่เห็นคลิป ความคิดเห็น และตำแหน่งของกัน การติดตามระหว่างกันถูกลบ และอีกฝ่ายไม่ได้รับแจ้ง) ดูและเลิกบล็อกได้ที่ Settings → Account → **Blocked accounts**; Apple ID ที่ถูกแบนเข้าสู่ระบบอีกไม่ได้ ดู [ADR-013](docs/adr/013-report-and-block.md) |
| **แชท** | คุยตัวต่อตัวกับคนที่ติดตามกันและกัน (ต้องติดตามกันทั้งสองฝ่ายและไม่มีการบล็อกระหว่างกัน): ปุ่ม **Message** ข้างปุ่ม Follow บนโปรไฟล์ของคนที่เราติดตามและติดตามเรากลับ, ไอคอนซองจดหมายที่ด้านซ้ายของแถบด้านบนในหน้า Profile เปิดกล่องข้อความ (มีจุดเมื่อมีข้อความที่ยังไม่อ่าน) และแท็บ Profile มีตัวเลขจำนวนบทสนทนาที่ยังไม่อ่าน — แต่ละคนพิมพ์ภาษาของตัวเอง แล้วอีกฝ่ายอ่านเป็นภาษาของตัวเองด้วยการแปลบน iPhone ของผู้อ่าน (Apple Translation; ภาษาที่อ่านเลือกได้ในหน้าสนทนา ค่าเริ่มต้นคือภาษาที่ฟัง) ส่วน Worker เก็บเฉพาะข้อความต้นฉบับ (1–1,000 ตัวอักษร เป็นข้อความธรรมดาที่เจ้าของระบบอ่านได้ ไม่ได้เข้ารหัสปลายทาง) ไม่มี push และไม่มี socket: หน้าสนทนาถามข้อความใหม่ทุก 5 วินาทีขณะเปิดอยู่ และแอปถามจำนวนที่ยังไม่อ่านทุก 60 วินาทีขณะใช้งาน; ข้อความที่ส่งไม่สำเร็จค้างอยู่ในหน้าสนทนาให้แตะส่งซ้ำ (หายเมื่อ force-quit); เมนู "…" ของหน้าสนทนาใช้รายงานและบล็อกอีกฝ่ายตาม [ADR-013](docs/adr/013-report-and-block.md) — ต้องรัน migration 025 ก่อน deploy Worker (รันและ deploy บน production แล้วเมื่อ 2026-12-02); SQL รันกับ PostgreSQL 18.3 ผ่าน PGlite แล้ว 77 จาก 77 ข้อ และตรวจบน iPhone จริงกับ Worker บน production แล้วเมื่อ 2026-12-02 (ผ่านทุกข้อที่ตรวจ ยังมีรายการที่ไม่ได้ตรวจ) ดู [ADR-014](docs/adr/014-chat-with-translation.md); ข้อความเสียงอยู่ในแถวถัดไป |
| **ข้อความเสียงในแชท** | อัดเสียงส่งในบทสนทนาเดิมได้ (ต้องติดตามกันและกันและไม่มีการบล็อกเหมือนข้อความตัวอักษร): ปุ่มไมโครโฟนในช่องพิมพ์ขณะที่ช่องว่าง แตะเพื่อเริ่มอัดและแตะอีกครั้งเพื่อหยุด (ไม่เกิน 60 วินาที สั้นกว่า 1 วินาทีจะทิ้ง) การอัดยังไม่ส่ง — iPhone ของผู้ส่งเขียนคำพูดเป็นข้อความเองด้วย Dictation ของ Apple (รองรับไทยกับรัสเซีย ผู้ส่งเลือกภาษาที่พูด ไม่ต้องขอสิทธิ์ Speech Recognition; ถ้าชุดภาษาของ Apple ยังไม่อยู่บนเครื่องจะมีปุ่มให้ดาวน์โหลด และถ้าเขียนไม่ได้ก็ส่งเป็นเสียงอย่างเดียวได้) แล้วแสดงการ์ดให้ฟังซ้ำและอ่านข้อความ (แก้ไม่ได้ ต้องอัดใหม่ ยาวได้ไม่เกิน 3,000 ตัวอักษร) ก่อนกดส่ง ฝั่งผู้รับเห็นความยาวกับปุ่มเล่นเสียงจริง และข้อความใต้ฟองที่แปลเป็นภาษาของผู้รับบน iPhone ของผู้รับ (แบบเดียวกับข้อความตัวอักษร) พร้อมปุ่มให้ iPhone อ่านคำแปลออกเสียงสด ๆ (ไม่มีไฟล์เสียงของคำแปล) ส่วนกล่องข้อความบอกว่าเป็นข้อความเสียงกับความยาว ไม่แสดงตัวข้อความ — Worker ไม่ได้ยินและไม่แปลอะไร เก็บไฟล์ m4a ใน R2 ที่ `chat-audio/` (ไม่เสิร์ฟผ่าน `/v1/media`: route นั้นตอบ `400`; ฟังได้ทาง `GET /v1/chats/<handle>/messages/<messageId>/audio` ที่ต้องล็อกอินเท่านั้น) กับข้อความที่ iPhone เขียนให้ใน Postgres เป็นข้อความธรรมดาที่เจ้าของระบบอ่านได้ ไม่ได้เข้ารหัสปลายทาง; การลบบัญชีลบไฟล์เสียงของทั้งสองทิศให้ด้วย (สูงสุด 1,000 ไฟล์ต่อครั้ง ที่เกินค้างใน R2 รอสคริปต์ที่ยังไม่ได้สร้าง) และไม่ถูกปฏิเสธเพราะมีข้อความเสียง; ต้องรัน migration 026 ก่อน deploy Worker — **สถานะตอนเขียน (2026-12-07): merge เข้า `main` ในเครื่องแล้วเมื่อ 2026-12-05 (`cd937be`) แต่ยังไม่ push และยังไม่มี TestFlight build; รัน migration 026 บน production แล้วเมื่อ 2026-12-07 (18:51 น.) และ deploy Worker ที่มี route เสียงแล้วในวันเดียวกัน (version `fdbe6fa8`, ย้อนกลับไป `6d80ab13` ได้) ตอนนี้จึงมีแต่การ Run `main` จาก Xcode ที่ส่งข้อความเสียงได้; รีวิวทั้ง branch แล้ว แก้ตามรีวิวสองรอบ และรีวิวรอบแก้ทั้งสองรอบแล้ว; พิสูจน์ SQL บน PGlite (PostgreSQL 18.7) แล้วเมื่อ 2026-12-05 ผ่านครบทั้ง 11 ข้อ (152 assertion) ไม่มีอะไรขวาง migration 026; ที่ยังไม่ได้รัน: การตรวจบน iPhone จริง 80 รายการ และการที่เจ้าของอ่านข้อความภาษาไทยในแอป** ดู [ADR-015](docs/adr/015-chat-voice-messages.md) |
| **Settings** | ดู **ภาษาของแอป** (อังกฤษหรือไทย ตามภาษาของ iPhone; แตะเพื่อไปเปลี่ยนเฉพาะของแอปในการตั้งค่า iOS), เลือก **ภาษาที่ฟัง** (listening language) และดาวน์โหลด/จัดการโมเดลภาษา (Whisper base สำหรับตรวจภาษาในคลิป) |
| **ลบบัญชี** | Settings → **Delete Account** (เห็นเฉพาะเมื่อล็อกอิน): ยืนยันด้วย Sign in with Apple อีกครั้ง แล้ว Worker เพิกถอน token ของ Apple, ลบไฟล์ใน R2 และลบบัญชีพร้อมคลิป ความคิดเห็น ไลก์ การติดตามและตำแหน่งที่แชร์ทั้งหมดทันที ย้อนกลับไม่ได้ (`DELETE /v1/users/me`) — ต้องตั้ง secret `APPLE_TEAM_ID`, `APPLE_KEY_ID`, `APPLE_PRIVATE_KEY` ที่ Worker ก่อน (วิธีสร้างกุญแจใน [deployment/README.md](deployment/README.md)) ดู [ADR-011](docs/adr/011-account-deletion.md) |
| **AI dubbing** | **ปุ่ม Choose audio ซ่อนอยู่ในแอปตอนนี้ทั้งสองที่** (rail ของฟีดไม่มีปุ่มเลือกเสียง; เครื่องเล่นเต็มจอที่เปิดจากหมุดบนแผนที่หรือตารางคลิปในโปรไฟล์ก็ไม่มีปุ่มเลือกเสียง และไม่เด้งหน้าต่างเลือกเสียงขึ้นเองตอนเปิด; โค้ดและการพากย์ยังอยู่; UI test เปิดปุ่มบนฟีดด้วย argument `UITEST_SHOW_CHOOSE_AUDIO` และบนเครื่องเล่นด้วย `UITEST_SHOW_PLAYER_CHOOSE_AUDIO`; สวิตช์คือ `AppRuntimeConfiguration.showsChooseAudio` กับ `showsPlayerChooseAudio`) — เมื่อเปิด: ผู้ชมเลือกฟังเสียงต้นฉบับหรือเสียงพากย์ AI ในภาษาของตัวเอง; แปลและสร้างเสียงบน iPhone ของผู้ชม แล้วแชร์ไฟล์ผ่านแคชบน R2 — รายละเอียดใน [deployment/AI_DUBBING.md](deployment/AI_DUBBING.md) |
| **Auth** | Sign in with Apple → แลก identity token เป็น session (access token อายุ 1 วัน + refresh token อายุ 90 วัน ต่ออายุทุกครั้งที่ใช้ — เมื่อได้ 401 แอปแลก token ใหม่เองโดยผู้ใช้ไม่ต้อง sign in ใหม่ ดู [ADR-007](docs/adr/007-token-refresh.md)); เลือกประเทศตอน login (build บน Simulator ใช้ `/v1/auth/dev` แทนได้) |
| **API** | REST บน Workers, validate input ฝั่งเซิร์ฟเวอร์ |
| **Debug** | แท็บ Log ในแอปและปุ่ม View Log ในแบนเนอร์ของการอัปโหลด (เฉพาะ build **Debug**, `#if DEBUG` ซึ่งตอนนี้มีแต่ตอนรันเทสต์ — Run จาก Xcode เป็น build Production ที่ไม่มีทั้งสองอย่าง) + `os.Logger` |

เอกสารสถาปัตยกรรม: [ARCHITECTURE.md](ARCHITECTURE.md) · บันทึกการตัดสินใจ (ADR): [docs/adr/](docs/adr/) · AI dubbing: [deployment/AI_DUBBING.md](deployment/AI_DUBBING.md) · CI/CD: [docs/ci-cd.md](docs/ci-cd.md)

## Architecture

```mermaid
flowchart LR
  subgraph client [iOS App]
    Feed[Video Feed]
    Map[Map Tab]
    Upload[Upload Tab]
    Dub[AI dubbing on device]
  end

  subgraph cloud [Cloudflare]
    Worker[marauders-api Worker]
    R2[(R2 marauders-videos)]
  end

  subgraph data [Neon]
    PG[(Postgres feed_videos, app_users, ...)]
  end

  Feed -->|GET /v1/feed| Worker
  Map -->|GET /v1/map/clips| Worker
  Upload -->|POST /v1/videos| Worker
  Feed -->|GET /v1/media/...| Worker
  Dub -->|GET/POST dubbed-audio| Worker
  Worker --> PG
  Worker --> R2
```

- **Neon** เก็บ `feed_videos` (`stream_url`, caption, พิกัด, `audio_assessment`), `app_users` (`@handle`, ประเทศ, พิกัดล่าสุด, รูปโปรไฟล์, สวิตช์แชร์ตำแหน่ง `shares_location`, สถานะ "พร้อมมีเพศสัมพันธ์" `ready_for_sex`), `comments` (ความคิดเห็นใต้คลิป), `video_likes` (ไลก์ของคลิป), `user_follows` (ใครติดตามใคร), `user_blocks` (ใครบล็อกใคร), `reports` (รายงานคลิป / ความคิดเห็น / คน), `banned_apple_subs` (Apple user id ที่ห้าม sign in), `chat_conversations` (บทสนทนาหนึ่งแถวต่อคู่ พร้อมเครื่องหมายอ่านแล้วของแต่ละฝ่าย), `chat_messages` (ข้อความต้นฉบับของแชท และของข้อความเสียง: `audio_key` ชี้ไปไฟล์ใน R2 กับ `audio_duration_ms` ความยาว; migration 026), `rate_limit_counters`, `dubbed_audio_reports`
- **R2** เก็บไฟล์ `.mp4` / `.mov` (วิดีโอ), `.jpg` / `.png` (รูปโปรไฟล์ `avatars/`), เสียงพากย์ AI `.m4a` (`translations/`) และเสียงของข้อความเสียงในแชท `.m4a` (`chat-audio/` เป็นของส่วนตัว ไม่เสิร์ฟผ่าน `/v1/media`)
- **Worker** อ่าน/เขียน DB, อัปโหลด/เสิร์ฟวิดีโอ (รองรับ **HTTP Range** สำหรับ AVPlayer)
- **iPhone** ทำงานหนักของ dubbing เอง (ตรวจภาษา, แปล, สร้างเสียง) และของแชท (แปลข้อความ, เขียนเสียงพูดของข้อความเสียงเป็นข้อความ, อ่านคำแปลออกเสียง) ไม่มี AI provider ฝั่งเซิร์ฟเวอร์

## Repository layout

```text
Marauders/
├── Marauders-ios/          # SwiftUI + AVFoundation (MVVM + Clean Architecture)
│   ├── Marauders/
│   │   ├── App/, Composition/   # entry point, dependency container
│   │   ├── Domain/              # Entities, UseCases, Repositories/Services (protocol)
│   │   ├── Data/                # API clients, Auth, Repositories, Services (cache, Whisper, ...)
│   │   ├── Shared/              # AppLog, AppRuntimeConfiguration, APIBaseURL (which Worker this build talks to), DevLogin (small helpers every layer may use)
│   │   └── Presentation/        # Feed, Map, Upload, Profile, Settings, Dubbing, Auth, Debug (Log), ...
│   ├── Config/             # Info-Additions.plist: Info.plist keys the build fills in (MARAUDERS_API_BASE_URL: production in both configurations, because there is one backend; MARAUDERS_CLIENT_KEY: "run by pass" in the project, which Jenkins overrides; the app starts only with it)
│   ├── Packages/           # MaraudersAuth: the session core as a local Swift package (ADR-009)
│   ├── MaraudersTests/     # unit tests (Swift Testing)
│   ├── MaraudersUITests/   # XCUITest
│   ├── Scripts/            # check-layers.sh (layer rules, warns in Debug builds), layer-exceptions.txt, layer-modules.txt, check-release-config.sh (Production guard), check-firebase-plist.sh (checks the plist of a TestFlight build), tests/
│   └── fastlane/           # lanes: test, build, beta
├── backend/                # Cloudflare Worker (TypeScript)
│   ├── src/                # index.ts (router), routes/, auth/, db/, audio/, media/
│   ├── sql/                # schema, seed, migrations 001–028
│   ├── scripts/            # deploy, dev, migrate, db:purge, reports (งานของเจ้าของ: ดูรายงาน ลบ แบน), HLS, test-*; lib/ (targets, migrations, deploy, r2, purge, reports) — ทุกตัวระบุ --env
│   ├── test/               # authDev, comments, commentsRoutes, likes, follows, followLists, friendLocations, health tests + fakes (users, neon); moderation/ (hidden rule, report, block, deny list); chat/ (send, read, the mutual rule, blocks, voice messages); scripts/ (tests of the scripts, reports.test.mjs included, and the environment guards)
│   ├── environments.json   # ตารางของ staging และ production (Worker, URL, bucket, ไฟล์ vars, phrase ยืนยัน)
│   └── wrangler.toml       # production = ระดับบน, staging = [env.staging]
├── .github/workflows/      # backend.yml: เทสต์ backend ออฟไลน์ (ไม่มี secret ไม่ deploy)
├── deployment/             # คู่มือ deploy, AI_DUBBING.md, video-pipeline.md
├── docs/                   # adr/, ci-cd.md
├── ARCHITECTURE.md
└── Jenkinsfile             # Jenkins → TestFlight
```

## Prerequisites

- **Xcode** (deployment target iOS 27.0 — ปรับใน Xcode ตามเครื่องคุณได้) · SwiftPM dependency (WhisperKit, lottie-spm) เป็นแพ็กเกจสาธารณะ ถูก resolve ตอน build ไม่ต้องใช้ token หรือสิทธิ์เข้าถึงพิเศษ
- **Node.js** (เวอร์ชันล่าสุดที่ Wrangler 4 รองรับ) สำหรับ Worker
- บัญชี **[Neon](https://neon.tech)** และ **[Cloudflare](https://dash.cloudflare.com)** (Workers + R2)

## Quick start

backend กำหนดไว้ 2 environment: **staging** (ทดลอง, dev login) และ **production** (แอปจริง) — แต่ละอันมี database, Worker และ R2 bucket ของตัวเอง แต่**ตอนนี้มีแค่ production** (เจ้าของตัดสินใจ 2026-11-20 ให้ใช้ backend ตัวเดียว: แอปทุก build ชี้ production และ staging ยังไม่ได้สร้าง; 2026-11-29 เอา build และ scheme Staging ของแอปออก เหลือ scheme เดียว `Marauders Production` ดู [ADR-010](docs/adr/010-environments.md)) ตารางเทียบและกติกาอยู่ที่ [deployment/README.md](deployment/README.md#environments) ขั้นตอนด้านล่างเขียนด้วย staging เพราะเป็นวิธีสร้าง environment ใหม่ (production ใช้ขั้นเดียวกันโดยเปลี่ยน `staging` เป็น `production`) ทุกคำสั่งของ backend ที่แตะข้อมูลต้องมี `--env` และไม่มีค่า default

### 1. Database (Neon)

สร้าง database ใหม่ที่ว่างใน Neon สำหรับ staging (อย่าใช้ branch ของ production — จะได้ข้อมูลผู้ใช้จริงติดมา) แล้วตั้ง connection string (ไม่ commit):

```bash
cd backend
npm install
cp .dev.vars.example .dev.vars.staging   # ใส่ DATABASE_URL (ของ staging), JWT_SIGNING_SECRET, APPLE_CLIENT_ID, DEV_LOGIN_SECRET สำหรับ npm run dev / db:migrate / deploy (APPLE_TEAM_ID, APPLE_KEY_ID, APPLE_PRIVATE_KEY ใช้ตอนลบบัญชีเท่านั้น ไม่ใส่ก็รันได้)
npm run db:migrate -- --env staging      # รัน migration ใน backend/sql/ (001–028 ยกเว้น 004 ที่ล้างข้อมูล รันเองเมื่อจำเป็น) และบันทึกใน schema_migrations
```

หรือรัน SQL ใน Neon SQL Editor ตามไฟล์ใน `backend/sql/` ทีละไฟล์

### 2. API (Cloudflare)

```bash
cd backend
npx wrangler login
npx wrangler r2 bucket create marauders-videos-staging
npm run deploy:staging                                      # เช็ก login → เทสต์ → แผน migration → migration → deploy → ตรวจ /health
npx wrangler secret bulk .dev.vars.staging --env staging    # secret ของ Worker staging (JWT_SIGNING_SECRET สร้างด้วย openssl rand -base64 48)
```

production: `npm run deploy:production` (ต้องพิมพ์ `production` ยืนยัน) — **ห้ามรัน `npx wrangler deploy` เปล่า ๆ** เพราะจะ deploy ไป production

ทดสอบ:

```bash
curl "https://<your-staging-worker>.workers.dev/health"           # {"status":"ok","environment":"staging","version":"…"}
curl "https://<your-staging-worker>.workers.dev/v1/feed?limit=5"
```

รายละเอียดเพิ่ม: [deployment/README.md](deployment/README.md)

### 3. iOS

1. เปิด `Marauders-ios/Marauders.xcodeproj`
2. URL ของ Worker มาจาก build setting `MARAUDERS_API_BASE_URL` (target Marauders → Build Settings → User-Defined): **Release-Production = production, Debug = production ด้วยตอนนี้ (มี backend ตัวเดียว)** (ไม่มี `/` ท้าย) — ถ้า fork repo นี้ให้ใส่ URL Worker ของคุณทั้งสองค่า และใน `backend/environments.json` ด้วย
3. เลือก scheme **Marauders Production** (scheme เดียวของแอป) แล้ว Run บน Simulator หรือเครื่องจริง (ต้องมีเน็ต) — Run ได้ build Release-Production ที่คุยกับ production; ไม่มีแท็บ **Log** ใน Run (แท็บ Log อยู่เฉพาะ build Debug ที่ Test action สร้าง)
4. ด่าน force update (build ที่เก่าเกินไปจะขึ้นหน้า "ต้องอัปเดต") อ่านเลข build ขั้นต่ำจาก Firebase Remote Config ผ่านไฟล์ `Marauders-ios/Marauders/GoogleService-Info.plist` — Run ธรรมดา**ไม่ต้องมีไฟล์นี้**: ถ้าไม่มี (หรือมีแต่ SDK เริ่มจากมันไม่ได้) แอปรันตามปกติและด่านเปิดอยู่ (Run ของ scheme Production เป็น build 1 และจะถูกบล็อกเหมือน build อื่นเมื่อมีไฟล์นี้และตั้ง `minimum_build` เกิน 1 ไว้ มีแต่ build Debug ของ Test action ที่ด่านข้ามให้) ไฟล์นี้ไม่อยู่ใน git เพราะ repo เป็น public (`.gitignore` กันไว้) ถ้าจะลองกับ Firebase ของตัวเอง ให้ดาวน์โหลดจาก Firebase console แล้ววางไว้ที่นั่น ส่วน build ที่ส่ง TestFlight ได้ไฟล์จาก Jenkins ผ่าน credential `marauders-firebase-plist` และ lane `beta` ตรวจก่อน build (`Scripts/check-firebase-plist.sh`) ดู [ADR-012](docs/adr/012-force-update.md) กับ [docs/ci-cd.md](docs/ci-cd.md)

build Production ที่ URL ไม่ตรงกับ production ใน `backend/environments.json` จะ build ไม่ผ่าน (Production guard) — build ส่ง TestFlight จึงชี้ผิดที่ไม่ได้ และ guard ตัวเดียวกันตรวจ executable ด้วยว่าไม่มี log ในแอปหรือ dev login ติดไป (ยกเว้น build สำหรับ Simulator ซึ่งมี dev login ได้ เพราะ TestFlight กับ App Store รับเฉพาะ build สำหรับเครื่องจริง — guard อ่านแพลตฟอร์มจาก `DTPlatformName` ใน Info.plist ที่ build เสร็จ และถ้าอ่านไม่ได้ก็นับเป็นเครื่องจริง) build Debug (ที่ Test action สร้าง) ชี้ที่อื่นชั่วคราวได้ด้วย environment `MARAUDERS_API_BASE_URL` (build Production ไม่อ่าน)

Simulator ไม่มี Apple ID: ตั้ง `DEV_LOGIN_SECRET` (≥ 32 ตัวอักษร) ให้ Worker ที่แอปคุยด้วย ซึ่งตอนนี้คือ **production** (ใส่ใน `backend/.dev.vars.production` และตั้งเป็น Worker secret ด้วย `wrangler secret put DEV_LOGIN_SECRET`; เมื่อมี staging แล้วให้ใช้ staging แทน) แล้ว Run scheme Production บน Simulator (ล็อกอินได้เอง เพราะ dev login ถูก compile เข้าทุก build สำหรับ Simulator) — แอปอ่าน secret จาก `backend/.dev.vars.production` ของ checkout นี้เอง หรือจาก environment `MARAUDERS_DEV_LOGIN_SECRET` (และ `MARAUDERS_DEV_LOGIN_LABEL` เลือกผู้ใช้ทดสอบ ค่าเริ่มต้น `simulator`) เช่น `SIMCTL_CHILD_MARAUDERS_DEV_LOGIN_SECRET=… xcrun simctl launch …` เพื่อล็อกอินผ่าน `POST /v1/auth/dev` — secret ไม่ถูกเก็บในโปรเจกต์ และแอปเสนอปุ่มนี้เฉพาะเมื่อคุยกับ host ที่ build กำหนด (ไม่ใช่ override); ระหว่างมี backend ตัวเดียว production จึงมี `DEV_LOGIN_SECRET` (เมื่อสร้าง staging แล้วให้ลบของ production — route จะตอบ `404`)

#### Scheme และ configuration

แอปมี scheme เดียวคือ `Marauders Production` (2026-11-29 เอา scheme Staging ออก ดู [ADR-010](docs/adr/010-environments.md)) กับ 2 build configuration ที่ชี้ไปที่ **backend production** ตัวเดียวกัน และใช้ bundle id เดียวกัน (`com.somsak.Marauders` — Worker ตรวจ Sign in with Apple กับ `APPLE_CLIENT_ID` ค่าเดียว) Run, Profile, Analyze และ Archive ของ scheme นี้ใช้ `Release-Production` ส่วน Test action ใช้ `Debug`

| | **Release-Production** | **Debug** |
|---|---|---|
| ใช้เมื่อ | Run จาก Xcode, Profile, Analyze และ Archive — ตัวเดียวกับที่ส่ง TestFlight / App Store | Test action ของ scheme เดียวกัน: unit test และ UI test (`fastlane test`, `xcodebuild test`, ⌘U) |
| Log ในแอป | ไม่มี | มี: แท็บ **Log** และปุ่ม **View Log** ในแบนเนอร์ของการอัปโหลด |
| dev login บน Simulator | มีเฉพาะ build สำหรับ Simulator (`#if targetEnvironment(simulator)`); build สำหรับเครื่องจริงไม่มี | มี (`#if DEBUG`) |
| override URL ด้วย environment, argument จำลอง session | ไม่มี | มี (`#if DEBUG`) |
| ด่าน force update | ทำงานตามปกติ (build 1 ที่ Run จาก Xcode ก็ถูกบล็อกเมื่อ `minimum_build` เกิน 1) | ข้าม |
| Worker | production | production |
| Production guard | รัน: URL ต้องเป็นของ production, ไม่มี `APIConfiguration.plist` ใน bundle และ executable ต้องไม่มี `DebugLogView` กับ `DevAuthAPIClient` (build สำหรับ Simulator มี `DevAuthAPIClient` ได้ ส่วน `DebugLogView` ห้ามมีทุกกรณี) | ข้าม |

ชื่อ configuration ฝั่ง debug ต้องมีคำว่า `Debug` อยู่ในชื่อ — Xcode ให้ flag `DEBUG` แก่ Swift package ในเครื่อง (`MaraudersAuth`) เฉพาะ configuration ที่ชื่อมีคำว่า Debug (ทดลองแล้ว: ชื่อ `Staging` เฉย ๆ ทำให้ build ไม่ผ่าน)

## API (สรุป)

| Method | Path | คำอธิบาย |
|--------|------|----------|
| `GET` | `/health` | health check: `{ "status": "ok", "environment": "staging" \| "production", "version": "<commit ที่ deploy>" }` (ไม่แตะ database ไม่มี secret) |
| `GET` | `/v1/map/clips?limit=20&country=<ISO2>` | หมุดแผนที่ ใช้ข้อมูลชุดเดียวกับฟีด (รวมคลิปของตัวเอง ยกเว้นที่ซ่อนตามรายงานและบล็อก) |
| `POST` | `/v1/auth/apple` | `{ identityToken, country?, supportsRefreshTokens? }` → `{ accessToken, refreshToken? }` (Sign in with Apple) — ถ้าส่ง `supportsRefreshTokens: true` จะได้ `refreshToken` กับ access token อายุ 1 วัน ถ้าไม่ส่งจะได้ access token อายุ 30 วันเหมือนเดิม (แอปรุ่นที่ติดตั้งไว้แล้วไม่ถูกบังคับให้ sign in ทุกวัน); หลังตรวจ identity token และก่อนสร้างหรือหาบัญชี Worker เช็ก Apple user id กับ deny list (`banned_apple_subs`): ถ้าอยู่ใน list ตอบ `403 { "error": "account not allowed" }`, ถ้าเช็กไม่ได้เพราะ database ล้มตอบ `500 sign in failed` (ไม่เคยเป็น `401`), `/v1/auth/dev` กับ `/v1/auth/refresh` ไม่เช็ก list (migration 024; ก่อนรัน 024 ทุกการ sign in ด้วย Apple ได้ `500`) |
| `POST` | `/v1/auth/dev` | `{ secret, label, country?, supportsRefreshTokens? }` → `{ accessToken, refreshToken? }` — เฉพาะเมื่อ Worker ตั้ง `DEV_LOGIN_SECRET`, ไม่งั้น `404` (ใช้กับ build บน Simulator) |
| `POST` | `/v1/auth/refresh` | `{ refreshToken }` → `{ accessToken, refreshToken }` — แลก refresh token (ใช้ได้ครั้งเดียว อายุ 90 วันนับจากที่ออก) เป็นคู่ใหม่ ไม่ต้องมี Bearer; token ที่ไม่รับ (ไม่รู้จัก, ถูกยกเลิก, หมดอายุ, ถูกใช้ซ้ำ) ตอบ `401` ข้อความเดียวกันหมด, body ผิดรูป `400`, ฐานข้อมูลพัง `500` (ไม่เคยเป็น `401`) |
| `POST` | `/v1/auth/signout` | `{ refreshToken }` → `204` — ยกเลิก refresh token ทั้งตระกูล (ตอบ `204` แม้เป็น token ที่ไม่รู้จัก), body ผิดรูป `400`, ไม่ต้องมี Bearer |
| `GET` | `/v1/feed?limit=20&cursor=<uuid>&country=<ISO2>` | ฟีด; ทุกคนเห็นคลิปชุดเดียวกัน รวมคลิปของตัวเอง ยกเว้นคลิปที่ผู้ดูที่ล็อกอินรายงานไว้ และคลิปของบัญชีที่มีการบล็อกกับผู้ดู (ฝ่ายใดบล็อกอีกฝ่ายก็ตาม) — guest ไม่มีอะไรถูกซ่อน, Bearer ที่ส่งมาและไม่ถูกต้องจะคืน 401; คำตอบมี `viewerID` เมื่อส่ง Bearer; ก่อนรัน migration 024 ฟีดตอบ `500` กับทุกคน รวมทั้ง guest |
| `POST` | `/v1/videos` | `multipart/form-data`: `file` + `latitude` + `longitude` + `caption` (ไม่บังคับ) + `audioAssessment` (JSON ไม่บังคับ) — ต้องส่ง `Authorization: Bearer <accessToken>`; โพสต์รูปส่ง `photo` แทน `file` ได้ 1 ถึง 10 ครั้ง (JPEG เท่านั้น ไม่เกิน 8 MB ต่อรูปและ 40 MB รวมกัน เรียงตามลำดับที่แสดง): ส่ง `file` พร้อม `photo` ได้ `400 send a file or photos, not both`, ไม่ส่งทั้งสองอย่างได้ `400 file is required`, `audioAssessment` ถูกข้ามสำหรับรูป และ `item.photoURLs` ในคำตอบคือ https URL ของรูปตามลำดับ (`streamURL` คือรูปแรก) หรือ `null` สำหรับคลิป |
| `DELETE` | `/v1/videos/:id` | ลบคลิปของตัวเอง (ลบทั้ง row และไฟล์ใน R2; โพสต์รูปลบทุกรูปที่ row ระบุไว้) — ต้องส่ง Bearer |
| `POST` | `/v1/users/me/location` | `{ latitude, longitude, whileClosed? }` — บันทึกพิกัดล่าสุดของผู้ใช้ที่ล็อกอิน → `{ latitude, longitude, sharesLocation }` (Bearer) — ถ้า `whileClosed: true` (แอปส่งตอนปิดอยู่) จะเก็บเฉพาะเมื่อผู้ใช้เปิดแชร์ตำแหน่งอยู่ ไม่เช่นนั้นตำแหน่งเดิมคงไว้ และแอปหยุดส่งเมื่อได้ `sharesLocation: false` |
| `GET` | `/v1/users/me/friend-locations` | ตำแหน่งล่าสุดของคนที่ผู้ใช้ติดตามและติดตามกลับ (ติดตามกัน) ซึ่งเปิดแชร์ตำแหน่ง → `{ sharing, located, items: [{ handle, avatarURL, latitude, longitude, locationUpdatedAt }] }` เรียงตามเวลาอัปเดตล่าสุด สูงสุด 500 คน พิกัดปัดเหลือทศนิยม 3 ตำแหน่ง (ประมาณ 100 เมตร) (Bearer) — ถ้าผู้ใช้เองไม่ได้เปิดแชร์ หรือยังไม่มีตำแหน่งของตัวเองในระบบ (`located: false`) จะได้ `items: []` เสมอ; บัญชีที่ถูกลบไปแล้วได้ `401`; คนที่มีการบล็อกกับผู้ดู (ฝ่ายใดก็ตาม) ไม่อยู่ในรายการเสมอ |
| `PUT` | `/v1/users/me/location-sharing` | `{ enabled: true \| false }` — เปิด / ปิดการแชร์ตำแหน่งกับคนที่ติดตามกัน → `{ sharesLocation }` ตอนเปิดจะลบตำแหน่งเดิมที่เก็บไว้ก่อนผู้ใช้ยินยอมทิ้ง (Bearer; ค่าอื่นที่ไม่ใช่ boolean ได้ `400`, เกิน 20 ครั้ง/นาทีต่อ user ได้ `429`; migration 020) |
| `GET` | `/v1/users/me` | โปรไฟล์ผู้ใช้ที่ล็อกอิน (handle, ประเทศ, พิกัดล่าสุด, จำนวนคลิป, `avatarURL`, `followerCount`, `followingCount`, `sharesLocation`, `readyForSex`) + คลิปของตัวเอง (Bearer) |
| `PATCH` | `/v1/users/me` | `{ handle?, readyForSex? }` — ส่งอย่างน้อยหนึ่งคีย์ คีย์ที่ไม่ส่งไม่ถูกแตะ: `handle` เปลี่ยน `@handle` ของตัวเอง (ตัวพิมพ์เล็ก, `a-z0-9._`, 1–63 ตัว, ตรวจคำสงวน) ซ้ำคืน `409`; `readyForSex` ต้องเป็น `true` หรือ `false` จริง ๆ (สตริง ตัวเลข `null` ได้ `400`) เปิด / ปิดสถานะ "พร้อมมีเพศสัมพันธ์" → `{ handle, readyForSex }` (Bearer); ถ้ายังไม่ได้รัน migration 027 คืน `500` แม้เปลี่ยนแค่ handle |
| `DELETE` | `/v1/users/me` | `{ authorizationCode }` (รหัสครั้งเดียวจากหน้าจอ Sign in with Apple; บัญชีทดสอบ `dev:` ไม่ต้องส่ง) — ลบบัญชีของตัวเองถาวร ตามลำดับ: Apple เพิกถอน token ก่อน, ลบไฟล์ใน R2 (รวมไฟล์เสียงของข้อความเสียงทั้งสองทิศ สูงสุด 1,000 ไฟล์ต่อครั้ง ส่วนที่เกินค้างอยู่ในที่เก็บรอสคริปต์กวาดที่ยังไม่ได้สร้าง และไม่ทำให้ลบบัญชีไม่ได้), แล้วลบแถวใน database ด้วยคำสั่งเดียว → `204` (ไม่มีบัญชีแล้วก็ `204` และถ้าส่งรหัสมาด้วย Worker ขอให้ Apple เพิกถอนสิทธิ์ที่รหัสนั้นสร้างหลังตอบ แบบพยายามเต็มที่); body ผิดหรือ Apple ไม่รับรหัส `400`, Apple ID ไม่ตรงกับบัญชี `403`, คลิปเกิน 17 คลิป `409` (ไม่ลบอะไร; นับคลิปที่เป็นของบัญชีนี้ เพดานเดิมคือ 18 และลดเหลือ 17 เพราะการลบไฟล์เสียงของแชทเพิ่มการเรียกคงที่อีกสองครั้ง (9 เป็น 11) ดู [ADR-011](docs/adr/011-account-deletion.md)), เกิน 5 ครั้งต่อชั่วโมง `429`, ยังไม่ได้ตั้ง secret ของ Apple `503`, Apple หรือ R2 ล้ม `502`, database ล้ม `500` (Bearer; ก่อนรัน migration 026 ตอบ `500` เพราะอ่านรายการข้อความเสียงไม่ได้ ซึ่งเกิดก่อนติดต่อ Apple หรือลบอะไร) |
| `POST` | `/v1/users/me/avatar` | `multipart/form-data`: `file` (JPEG/PNG ≤ 5 MB) → อัปโหลด R2 แล้วคืน `{ avatarURL }` (Bearer) |
| `DELETE` | `/v1/users/me/avatar` | ลบรูปโปรไฟล์ของตัวเอง (ลบไฟล์ใน R2) → `{ avatarURL: null }` (Bearer) |
| `GET` | `/v1/users/<handle>` | โปรไฟล์สาธารณะของคนอื่น (handle, ประเทศ, จำนวนคลิป, `avatarURL`, คลิป, `followerCount`, `followingCount`, `readyForSex` — ส่งให้ทุกคนที่เปิดดู รวมถึง guest) — ไม่ต้องล็อกอิน; ถ้าส่ง Bearer มาจะได้ `followedByViewer` (ผู้ดูติดตามบัญชีนี้อยู่ไหม), `followsViewer` (บัญชีนี้ติดตามผู้ดูกลับอยู่ไหม) กับ `isViewer` (เป็นโปรไฟล์ของผู้ดูเองไหม) ด้วย ส่วน guest ได้ `false` ทั้งสามค่า และถ้าส่ง Bearer ที่ไม่ถูกต้องจะคืน 401 เหมือนฟีด; บัญชีที่มีการบล็อกกับผู้ดู (ฝ่ายใดก็ตาม) ได้ `404 profile not found` เหมือนบัญชีที่ไม่มี และคลิปที่ผู้ดูรายงานไว้ไม่อยู่ในรายการคลิป |
| `PUT` / `DELETE` | `/v1/users/<handle>/follow` | ติดตาม / เลิกติดตามบัญชีนั้น (Bearer; ทำซ้ำได้ ไม่นับซ้ำ) คืน `{ following, followerCount, viewerFollowingCount }` หลังเปลี่ยนแล้ว (`followerCount` ของบัญชีนั้น, `viewerFollowingCount` จำนวนบัญชีที่ผู้ดูติดตามอยู่); handle ผิดรูปแบบได้ `400`, บัญชีที่ไม่มี หรือที่มีการบล็อกกับผู้ดู ได้ `404`, ติดตามตัวเองได้ `422`, บัญชีของผู้ดูที่ถูกลบไปแล้วได้ `401`, เกิน 30 ครั้ง/นาทีต่อ user ได้ `429` (`user_follows`, migration 019) |
| `GET` | `/v1/users/<handle>/followers` และ `/following` | รายชื่อบัญชีที่ติดตามโปรไฟล์นั้น / ที่โปรไฟล์นั้นติดตามอยู่ เรียงใหม่สุดก่อน (ต้องล็อกอิน: Bearer) คืน `{ items: [{ handle, avatarURL, followedByViewer, isViewer }], nextCursor }`; `limit` 1–50 (ค่าเริ่มต้น 20) และ `cursor` ที่เป็นค่าทึบซึ่ง Worker สร้างให้ (ส่งกลับมาตามเดิม ไม่ใช่ของ Worker ได้ `400`); handle ผิดรูปแบบได้ `400`, บัญชีที่ไม่มี หรือที่มีการบล็อกกับผู้ดู ได้ `404` (และรายการไม่มีบัญชีที่มีการบล็อกกับผู้ดู), ไม่ได้ล็อกอินได้ `401`, เกิน 60 ครั้ง/นาทีต่อ user ได้ `429` (`follow-list`) ไม่ต้องมี migration เพิ่ม (ใช้ index ของ migration 019) |
| `GET` / `POST` | `/v1/videos/:id/dubbed-audio?source=<sha256>&lang=<code>` | แคชเสียงพากย์ AI ที่แชร์กัน: GET (guest อ่านได้) คืน `missing` / `ready` + URL; POST (Bearer, `audio/mp4`, `X-Source-SHA256`) อัปโหลดเสียงที่สร้างบนเครื่อง; `/thai-audio` เป็น path เดิมของแอปรุ่นเก่า (= `lang=th`); `?kind=text` ใช้กับข้อความแปล/คำบรรยาย: GET อ่าน, POST (Bearer, ≤ 16 KiB) บันทึกครั้งแรกครั้งเดียว และถูกลบพร้อมเสียงเมื่อมีการรายงานจนลบ |
| `POST` | `/v1/videos/:id/dubbed-audio/report?lang=<code>` | รายงานเสียงพากย์ที่แชร์ว่าไม่ดี (Bearer + header `X-Source-SHA256` ต้องตรงกับคลิปปัจจุบัน ไม่งั้น `409`) — ผู้รายงานต่างกัน 2 คน หรือเจ้าของคลิป/ผู้อัปโหลด 1 คน ทำให้ไฟล์ถูกลบ (migration 016) |
| `GET` | `/v1/videos/:id/comments?limit=30&cursor=<uuid>` | ความคิดเห็นใต้คลิป เรียงใหม่สุดก่อน (ไม่ต้องล็อกอิน; ถ้าส่ง Bearer ที่ไม่ถูกต้องคืน 401) — `limit` เริ่มต้น 30 สูงสุด 50, `cursor` คือ id ของความคิดเห็นสุดท้ายในหน้าก่อน (ถ้าความคิดเห็นนั้นถูกลบไปแล้วจะได้หน้าว่างกับ `nextCursor` เป็น null แอปจึงเริ่มโหลดใหม่จากล่าสุด); คืน `{ items, nextCursor }` แต่ละรายการมี `id`, `body`, `language`, `createdAt`, `authorName`, `authorAvatarURL`, `canDelete` (จริงสำหรับความคิดเห็นของผู้ดูเอง และทุกความคิดเห็นใต้คลิปของผู้ดู) และ `postedByViewer` (จริงเฉพาะความคิดเห็นที่ผู้ดูเขียนเอง); ความคิดเห็นของบัญชีที่มีการบล็อกกับผู้ดู และที่ผู้ดูรายงานไว้ จะไม่อยู่ในรายการ และคลิปที่ซ่อนจากผู้ดูได้ `404` |
| `POST` | `/v1/videos/:id/comments` | `{ body, language? }` — เขียนความคิดเห็น (Bearer) request ใหญ่ได้ไม่เกิน 16 KiB (`413`) ตัดช่องว่างหัวท้ายกับอักขระควบคุมที่ไม่ใช่ tab/ขึ้นบรรทัดออก แล้วต้องยาว 1–500 ตัวอักษร (นับเป็น code point) มีอย่างน้อยหนึ่งตัวที่มองเห็น (ข้อความที่มีแต่ช่องว่าง อักขระ zero-width ตัวเติมฮันกึล หรือ variation selector ถูกปฏิเสธ) และไม่มี surrogate เดี่ยว ไม่งั้น `422` (การขึ้นบรรทัดเก็บไว้ไม่เกิน 10 ครั้ง ครั้งที่เกินถูกเก็บเป็นช่องว่าง กันความคิดเห็นเดียวสูงเป็นร้อยบรรทัด); `language` เก็บเฉพาะภาษาที่แอปแปลได้ (22 ภาษา) นอกนั้นเป็น null; คืน `201 { comment }`; คลิปที่ไม่มีหรือซ่อนจากผู้เขียน (มีการบล็อกกับเจ้าของคลิป หรือผู้เขียนรายงานคลิปนั้นไว้) ได้ `404` และไม่เขียนอะไร; `401 account not found` เมื่อ token ยังไม่หมดอายุแต่แถวผู้ใช้ใน `app_users` ถูกลบไปแล้ว; จำกัด 10 ครั้ง / 60 วินาทีต่อผู้ใช้ (`429`) (migration 017) |
| `DELETE` | `/v1/videos/:id/comments/:commentId` | ลบความคิดเห็น — ผู้เขียนหรือเจ้าของคลิปเท่านั้น (Bearer) คนอื่นได้ `404` |
| `PUT` / `DELETE` | `/v1/videos/:id/like` | กดถูกใจ / เลิกถูกใจคลิป (Bearer; ทำซ้ำได้ ไม่นับซ้ำ) คืน `{ liked, likeCount }` หลังเปลี่ยนแล้ว; คลิปที่ไม่มีหรือซ่อนจากผู้ดู (บล็อก / รายงาน) ได้ `404` ทั้งตอนกดและตอนเลิกกด, บัญชีที่หายไปแล้วได้ `401`, เกิน 60 ครั้ง/นาทีต่อ user ได้ `429` (`video_likes`, migration 018) |
| `POST` | `/v1/reports` | `{ kind: "clip" \| "comment" \| "user", target, reason, note?, alsoBlock? }` — รายงานคลิป / ความคิดเห็น / คน (Bearer); `target` คือ id ของคลิปหรือความคิดเห็น หรือ `@handle`; `reason` เป็นหนึ่งใน `spam`, `harassment`, `sexual`, `violence`, `hate`, `private_info`, `other`; `note` ไม่บังคับ ไม่เกิน 300 ตัวอักษร (นับเป็น code point); `alsoBlock` ไม่บังคับ ถ้าเป็น `true` และเป้าหมายมีเจ้าของบัญชีที่ไม่ใช่ผู้รายงาน จะบล็อกเจ้าของและลบการติดตามระหว่างกันใน statement เดียวกัน (สำเร็จทั้งคู่หรือไม่ทำเลย) → `201 { "reported": true, "blocked": <bool> }` สำหรับรายงานใหม่ และ `200` ที่ body เดิมสำหรับรายงานซ้ำ (เก็บเหตุผลกับหมายเหตุของครั้งแรก); เป้าหมายที่ไม่มี หรือถูกซ่อนจากผู้รายงานเพราะการบล็อก ได้ `404` (ดังนั้นการส่งซ้ำของรายงานที่บล็อกไปแล้วก็ได้ `404`), รายงานคลิป / ความคิดเห็น / บัญชีของตัวเอง หรือหมายเหตุเกิน 300 ตัวอักษร ได้ `422`, body ผิดรูปแบบ `400`, เกิน 4 KiB `413`, บัญชีที่หายไปแล้ว `401`, เกิน 30 ครั้ง/ชั่วโมงต่อ user ได้ `429`, database ล้ม `500`; การรายงานซ่อนคลิปหรือความคิดเห็นให้ผู้รายงานคนนั้นเท่านั้น ส่วนการรายงานคนไม่ซ่อนอะไรเอง (`reports`, migration 024) |
| `PUT` / `DELETE` | `/v1/users/<handle>/block` | บล็อก / เลิกบล็อกบัญชีนั้น (Bearer; ทำซ้ำได้) คืน `{ blocked: true }` หรือ `{ blocked: false }`; `PUT` ลบการติดตามระหว่างสองบัญชีทั้งสองทิศใน statement เดียวกับที่เพิ่มการบล็อก ส่วน `DELETE` เอาแค่การบล็อกออกและไม่คืนการติดตาม; handle ผิดรูปแบบได้ `400`, บัญชีที่ไม่มีได้ `404`, บล็อกตัวเองได้ `422`, บัญชีของผู้ดูที่หายไปแล้วได้ `401`, เกิน 30 ครั้ง/นาทีต่อ user ได้ `429`; คำตอบเหมือนกันไม่ว่าอีกฝ่ายจะเคยบล็อกผู้ดูหรือไม่ และไม่มีอะไรถูกส่งไปหาอีกฝ่าย (`user_blocks`, migration 024) |
| `GET` | `/v1/users/me/blocks` | บัญชีที่ผู้ดูบล็อกไว้ เรียงการบล็อกล่าสุดก่อน → `{ items: [{ handle, avatarURL }] }` สูงสุด 200 รายการ ไม่มี cursor (การบล็อกที่เก่ากว่านั้นไม่อยู่ในรายการ) และไม่มี rate limit ของตัวเอง (Bearer; ไม่ได้ล็อกอินได้ `401`) |
| `GET` | `/v1/chats` | กล่องข้อความ (Bearer; guest หรือ session ที่ไม่ถูกต้องได้ `401`) → `{ items: [{ handle, avatarURL, unread, lastMessage: { id, body, language, createdAt, fromViewer, voice? } }], unreadCount }` (`voice` คือ `{ durationMs }` มีเฉพาะเมื่อข้อความล่าสุดเป็นข้อความเสียง ซึ่ง `body` ของมันคือข้อความที่เขียนจากเสียง และเป็น `''` เมื่อเป็นเสียงอย่างเดียว) เรียงบทสนทนาที่มีข้อความล่าสุดก่อน สูงสุด 50 รายการและไม่มี cursor ส่วน `unreadCount` นับทุกบทสนทนาที่ผู้ดูเห็นได้ ไม่ใช่แค่ 50 รายการที่แสดง; บทสนทนากับบัญชีที่มีการบล็อกกับผู้ดู (ฝ่ายใดก็ตาม) ไม่อยู่ในรายการและไม่ถูกนับ; เกินขีดจำกัด `chat-read` (ถังเดียวกับอีกสี่ route ด้านล่าง: 120 ครั้ง/นาทีต่อ user) ได้ `429`; database ล้มได้ `500` แบบ generic ที่ log เฉพาะ SQLSTATE กับข้อความของฐานข้อมูล ไม่เคย log ข้อความแชท; ก่อนรัน migration 025 route แชททุกตัวตอบ `500` (`chat_conversations`, `chat_messages`, migration 025, [ADR-014](docs/adr/014-chat-with-translation.md)) และก่อนรัน migration 026 กล่องข้อความตอบ `500` เช่นกัน เพราะ statement ของมันอ่านคอลัมน์ใหม่ของ `chat_messages` (จำนวนที่ยังไม่อ่านกับเครื่องหมายอ่านแล้วไม่กระทบ; [ADR-015](docs/adr/015-chat-voice-messages.md)) |
| `GET` | `/v1/chats/unread` | `{ unreadCount }` อย่างเดียว สำหรับการเช็กทุก 60 วินาทีของแอป (Bearer; ใช้ถัง `chat-read` เดียวกัน) — บทสนทนาหนึ่งยังไม่อ่านสำหรับผู้ดูเมื่อข้อความล่าสุดมาจากอีกฝ่ายและใหม่กว่าเครื่องหมายอ่านแล้วของผู้ดู |
| `GET` / `POST` | `/v1/chats/<handle>/messages` | **GET** `?limit=&before=&after=` (Bearer) → `{ items, nextCursor, canSend }` ข้อความเรียงใหม่สุดก่อนตาม `(created_at, id)`; `limit` เริ่มต้น 30 สูงสุด 50 (นอกช่วงได้ `400`); `before` (id ของข้อความในบทสนทนานี้) เลื่อนไปข้อความเก่ากว่า ส่วน `after` ขอข้อความที่ใหม่กว่า ส่งทั้งสองพร้อมกันได้ `400`, id ที่ไม่ใช่ UUID ได้ `400 invalid cursor`, id จากบทสนทนาอื่นได้หน้าว่าง; แต่ละรายการมี `id`, `body`, `language`, `createdAt`, `fromViewer`, `clientId` (เฉพาะข้อความของผู้ดูเอง) และ `voice` (`{ durationMs }` เฉพาะข้อความเสียง ซึ่ง `body` คือข้อความที่เขียนจากเสียง และกุญแจของไฟล์เสียงไม่อยู่ใน JSON); `canSend` บอกว่าสองฝ่ายยังติดตามกันอยู่ไหม (ประวัติยังอ่านได้แม้เลิกติดตามกันแล้ว); บัญชีที่ไม่มี หรือที่มีการบล็อกกับผู้ดู (ฝ่ายใดก็ตาม) ได้ `404 profile not found`. **POST** `{ body, language?, clientId }` (Bearer; JSON เกิน 32 KiB ได้ `413`, handle หรือ body ผิดรูปแบบ `400`) ส่งข้อความตัวอักษร (ข้อความเสียงใช้ route ถัดไป): `clientId` เป็น UUID ที่แอปสร้างต่อข้อความ จึงส่งซ้ำด้วย `clientId` เดิมได้โดยไม่ลงข้อความซ้ำ; ข้อความผ่านกฎของคอมเมนต์ (ตัดช่องว่างหัวท้ายกับอักขระควบคุม ขึ้นบรรทัดเก็บไว้ไม่เกิน 10 ครั้ง) และต้องยาว 1–1,000 ตัวอักษร (นับเป็น code point) ไม่งั้น `422`; statement เดียวตัดสินว่าผู้รับมีอยู่และไม่มีการบล็อกกับผู้ส่งฝ่ายใด (ไม่งั้น `404 profile not found`), ไม่ใช่ตัวผู้ส่งเอง (`422 cannot message yourself`) และสองฝ่ายติดตามกันและกัน (ไม่งั้น `403 not mutual`) → `201 { message }` สำหรับข้อความใหม่, `200` พร้อมข้อความที่เก็บไว้เมื่อ `clientId` เดิมเคยส่งไปแล้ว (ไม่เขียนอะไรซ้ำ), `409 try again` เมื่อสองคำขอที่ใช้ `clientId` เดียวกันมาพร้อมกันพอดี; เกิน 30 ครั้ง/นาทีต่อ user ได้ `429` (`chat-send`); ก่อนรัน migration 026 ทั้ง GET และ POST ตอบ `500` เพราะ statement ของทั้งสองอ่านหรือเขียนคอลัมน์ใหม่ของ `chat_messages` ([ADR-015](docs/adr/015-chat-voice-messages.md)) |
| `POST` | `/v1/chats/<handle>/voice` | `multipart/form-data` (Bearer): `file` (m4a 1–1,000,000 ไบต์ ชนิด `audio/mp4` หรือชื่อลงท้าย `.m4a` และมี `ftyp` ที่ไบต์ 4–7), `durationMs` (จำนวนเต็ม 1–60,000), `clientId` (UUID ที่แอปสร้างต่อข้อความ), `body` (ข้อความที่ iPhone ของผู้ส่งเขียนจากเสียง ไม่ส่งหรือว่างคือเสียงอย่างเดียว เก็บเป็น `''` ส่วนที่มีต้องผ่านกฎข้อความของคอมเมนต์และไม่เกิน 3,000 ตัวอักษรนับเป็น code point) และ `language` (ส่งเฉพาะเมื่อมีข้อความ) — อ่าน request ได้ไม่เกิน 1.25 MiB (เกินได้ `413 request too large`), handle ผิดรูปแบบ ฟอร์มผิดรูปแบบ หรือไม่มี `file` ได้ `400`, ไฟล์ผิดชนิดหรือขนาด `durationMs` นอกช่วง หรือ `body` ไม่ผ่านกฎ ได้ `422`; ไฟล์เสียงถูกเก็บใน R2 ที่ `chat-audio/<uuid สุ่ม>.m4a` (`cache-control: private, no-store`) ก่อน (เขียนไม่สำเร็จ `500 storage write failed` และไม่แตะ database) แล้ว statement เดียวกับการส่งข้อความตัวอักษรตัดสินว่ามีข้อความไหม: `201 { message }` (มี `voice`) สำหรับข้อความใหม่, `200` พร้อมข้อความที่เก็บไว้เมื่อ `clientId` เดิมเคยส่งไปแล้ว, `404 profile not found`, `422 cannot message yourself`, `403 not mutual`, `409 try again`; ไฟล์ที่ไม่มีข้อความไหนชี้ถึงถูกลบ (ลองสามครั้ง) แต่ถ้าไม่รู้ผลของ statement (ไม่มี SQLSTATE เช่น timeout หรือ SQLSTATE กลุ่ม 08, 40003 และกลุ่ม 57P ที่บอกว่าการเชื่อมต่อหรือ server หายไป) เก็บไฟล์ไว้ไม่ลบ; `language` ถูกเก็บเฉพาะเมื่อมีข้อความ; เกิน 10 ครั้ง/นาทีต่อ user ได้ `429` (`chat-voice-send`); ก่อนรัน migration 026 ตอบ `500` (`audio_key`, `audio_duration_ms`, migration 026, [ADR-015](docs/adr/015-chat-voice-messages.md)) |
| `GET` | `/v1/chats/<handle>/messages/<messageId>/audio` | ไฟล์เสียงของข้อความเสียงหนึ่งข้อความ ให้เฉพาะสองฝ่ายของบทสนทนา (Bearer): `200` พร้อมไฟล์ทั้งก้อน (`content-type: audio/mp4`, `content-length`, `cache-control: private, no-store`, `x-content-type-options: nosniff`; ไม่รองรับ `Range` และ `HEAD` ตอบ `405`); statement เดียวตัดสินสิทธิ์: บัญชีที่ไม่มี หรือที่มีการบล็อกกับผู้ดู (ฝ่ายใดก็ตาม) ได้ `404 profile not found`; ข้อความที่ไม่ได้อยู่ในบทสนทนาของผู้ดูกับคนนั้น เป็นข้อความตัวอักษร ไม่มีอยู่ หรือไฟล์หายจาก R2 ได้ `404 message not found` (ไม่เคยเป็น `403` จึงบอกไม่ได้ว่ามีข้อความอยู่); id ที่ไม่ใช่ UUID ได้ `400 invalid message id`; อ่านไม่สำเร็จ `500 failed to load audio`; ใช้ถัง `chat-read` เดียวกับ route อ่านอื่น (`429`); กุญแจของไฟล์ไม่ออกจาก Worker (ไม่อยู่ใน response, header หรือ log); ก่อนรัน migration 026 ตอบ `500` ([ADR-015](docs/adr/015-chat-voice-messages.md)) |
| `POST` | `/v1/chats/<handle>/read` | `{ throughMessageId }` (Bearer; id ที่ไม่ใช่ UUID ได้ `400`, JSON เกิน 32 KiB ได้ `413`) — เลื่อนเครื่องหมายอ่านแล้วของผู้ดูในบทสนทนานั้นไปที่ค่าที่มากกว่าระหว่างเครื่องหมายเดิมกับเวลาสร้างของข้อความนั้น จึงไม่เลื่อนถอยหลัง และข้อความที่มาหลังข้อความที่แอปแสดงยังเป็นยังไม่อ่าน → `{ "status": "read" }`; บัญชีที่ไม่มี หรือที่มีการบล็อกกับผู้ดู (ฝ่ายใดก็ตาม) ได้ `404 profile not found`, id ที่ไม่ได้อยู่ในบทสนทนานี้ได้ `404 message not found`; ใช้ถัง `chat-read` เดียวกัน (`429`) |
| `GET` / `HEAD` | `/v1/media/videos/<uuid>.{mp4,mov}` | สตรีมไฟล์วิดีโอจาก R2 |
| `GET` / `HEAD` | `/v1/media/avatars/<uuid>.{jpg,png}` | สตรีมไฟล์รูปโปรไฟล์จาก R2 |
| `GET` / `HEAD` | `/v1/media/chat-audio/…` | ตอบ `400 invalid media path` เสมอ — เสียงของแชทเป็นของส่วนตัว route `/v1/media` เปิดให้ทุกคน จึงไม่เสิร์ฟมัน ฟังได้ทาง `GET /v1/chats/<handle>/messages/<messageId>/audio` ที่ต้องล็อกอินเท่านั้น |

**ข้อจำกัดอัปโหลด (server):** วิดีโอ MP4 / QuickTime สูงสุด 100 MB · รูปโปรไฟล์ JPEG / PNG สูงสุด 5 MB · โพสต์รูป JPEG สูงสุด 10 รูป รูปละไม่เกิน 8 MB และรวมกันไม่เกิน 40 MB (ตรวจจากไบต์แรก `FF D8 FF` ของไฟล์ ไม่เชื่อชนิดที่ client ประกาศ) · เสียงพากย์ AI สูงสุด 4 MiB (AAC/M4A) · ข้อความเสียงในแชท m4a สูงสุด 1,000,000 ไบต์ (อ่าน request ได้ไม่เกิน 1.25 MiB, ความยาว 1–60 วินาที)

**ประเทศตอน login:** แอปส่ง `country` เป็น ISO 3166-1 alpha-2 (เช่น `TH`) พร้อม identity token; Worker ตรวจรูปแบบแล้วเก็บใน `app_users.country` (ไม่ทับค่าที่มีอยู่)

**กรองแผนที่ตามประเทศ:** แท็บ Map มีตัวกรองเลือกดูเฉพาะโพสต์ของคนประเทศนั้น โดยส่ง `country` ไปกับ `/v1/map/clips` (ฝั่ง Worker join `feed_videos.owner_user_id` กับ `app_users.country`)

**แผนที่สไตล์ Instagram:** แท็บ Map เป็นแผนที่เต็มจอ ไม่มี navigation bar มีเมนูตัวกรอง (ประเทศ / ใกล้ฉัน) โดยเริ่มต้นแสดงทุกประเทศ และปุ่มหาตำแหน่ง หมุดวงกลมถูกจัดกลุ่มอัตโนมัติ (clustering) ตามระยะ zoom — แตะกลุ่มเพื่อซูมเข้า แตะหมุดเดี่ยวเพื่อเล่นวิดีโอทันที (วนซ้ำ มีปุ่มไปเล่นในฟีด) (แถบค้นหาแบบ client-side ยังซ่อนไว้ เปิดใช้ได้ด้วย `MapView.isSearchVisible`)

**บันทึกตำแหน่งผู้ใช้:** เมื่อผู้ใช้ให้สิทธิ์และแอปได้พิกัดครั้งแรกในเซสชัน หน้า Map จะส่งพิกัดไปที่ `POST /v1/users/me/location` (ครั้งเดียวต่อการเปิดแอป) → เก็บใน `app_users.latitude/longitude` ส่วนผู้ที่เปิดแชร์ตำแหน่ง แอปจะส่งพิกัดเพิ่มอีกทั้งระหว่างที่ใช้แอปและตอนปิดแอป (ดูหัวข้อแชร์ตำแหน่ง)

**แชร์ตำแหน่งกับคนที่ติดตามกัน:** ในแท็บ Map มีปุ่ม **แชร์ตำแหน่ง** ค่าเริ่มต้นปิด กดแล้วแอปจะถามยืนยันก่อน (บอกว่าใครจะเห็นอะไร) เมื่อเปิดแล้วปุ่มเปลี่ยนเป็น **กำลังแชร์ตำแหน่ง** ขอบสีเขียว และกดครั้งเดียวก็ปิดได้ทันทีโดยไม่ต้องยืนยัน การแชร์เป็นแบบแลกกัน: ผู้ใช้จะเห็นตำแหน่งของคนที่ตัวเองติดตามและติดตามกลับเฉพาะเมื่อ**ทั้งสองฝ่าย**เปิดแชร์ และตัวเองต้องมีตำแหน่งในระบบแล้วด้วย (ไม่มีใครแอบดูคนอื่นโดยที่ตัวเองไม่ถูกเห็นได้) คนที่ปิดแชร์จะไม่เห็นใครเลย และเลิกติดตามฝ่ายใดฝ่ายหนึ่งก็หยุดเห็นกันทันที ตอนเปิดแชร์ Worker จะลบตำแหน่งเดิมที่แท็บ Map เคยเก็บไว้ก่อนผู้ใช้ยินยอม คนอื่นจึงเห็นเฉพาะตำแหน่งหลังจากเปิดแชร์ (แอปส่งตำแหน่งใหม่ทันที ระหว่างรอแผนที่ขึ้นว่า "กำลังหาตำแหน่งของคุณ…") หน้า Settings ก็มีสวิตช์เดียวกัน จึงปิดได้แม้ปิดสิทธิ์ตำแหน่งไปแล้ว (แท็บ Map จะถูกปิดไว้) และหน้าขอสิทธิ์ตำแหน่งของแท็บ Map มีปุ่ม "หยุดแชร์ตำแหน่ง" ให้ด้วย แอปถามสถานะการแชร์ใหม่ทุกครั้งที่กลับเข้าแอป ระหว่างที่ยังไม่รู้สถานะ ปุ่มจะขึ้นวงหมุนแทนเปิด / ปิด บนแผนที่ คนที่ติดตามกันแสดงเป็นรูปโปรไฟล์ในวงสีเขียว พร้อม handle และเวลาที่อัปเดตล่าสุด (เช่น "5 นาทีที่แล้ว") โดยแสดงตำแหน่งล่าสุดเสมอไม่ว่าจะเก่าแค่ไหน แตะแล้วเปิดโปรไฟล์ แผนที่ถามตำแหน่งเพื่อนใหม่ทุก 60 วินาทีระหว่างที่เปิดอยู่ ถ้าถามไม่สำเร็จติดกันเกิน 5 นาที หมุดเพื่อนจะถูกเอาออกจนกว่าจะถามสำเร็จ ผู้ที่เปิดแชร์จะส่งพิกัดเมื่อเปิดแอปหรือกลับเข้าแอป และไม่บ่อยกว่าทุก 5 นาทีระหว่างที่แอปเปิดอยู่ (ความแม่นยำประมาณ 100 เมตร) และตอนปิดแอปก็ยังส่งต่อ (แบบเดียวกับ Protego) ด้วยบริการตำแหน่งแบบประหยัดแบตของ iOS: เมื่อเครื่องย้ายไปราว 500 เมตร และเมื่อไปถึงที่ที่อยู่นาน iOS จะปลุกแอปหรือเปิดแอปขึ้นมาเบื้องหลังให้ส่งพิกัด ต้องให้สิทธิ์ตำแหน่ง "เสมอ" (ตอนล็อกอินขออยู่แล้ว ถ้าผู้ใช้ลดสิทธิ์ทีหลัง หน้า Settings จะบอกและมีปุ่มไปตั้งค่า) ไม่ใช้ background mode `location` จึงไม่มีลูกศรสีน้ำเงินค้างบนแถบสถานะ แอปไม่ขอสิทธิ์ตำแหน่งเพิ่ม ตำแหน่งที่ขอไว้ก่อนผู้ใช้ปิดแชร์หรือออกจากระบบจะถูกทิ้งไม่ส่ง และการออกจากระบบจะหยุดส่งตอนปิดแอปด้วย ข้อควรรู้: การออกจากระบบหรือลบแอปไม่ได้ปิดการแชร์ และเพราะไม่จำกัดอายุตำแหน่ง ตำแหน่งสุดท้ายจะยังแสดงให้คนที่ติดตามกันเห็นจนกว่าจะปิดแชร์ ข้อความขอสิทธิ์ตำแหน่งของ iOS บอกแล้วว่าตำแหน่งจะแสดงให้คนอื่นเห็นเฉพาะเมื่อเปิดแชร์ และเฉพาะคนที่ติดตามกัน และเมื่อเปิดแชร์ แอปจะส่งตำแหน่งตอนเคลื่อนที่แม้ปิดแอปอยู่

**ลำดับการ deploy การแชร์ตำแหน่ง:** รัน `cd backend && npm run db:migrate -- --env <env>` (migration 020 เพิ่มคอลัมน์ `app_users.shares_location` ค่าเริ่มต้น `false`) ก่อน แล้วค่อย `npm run deploy:<env>` (ซึ่ง migrate ก่อน deploy ให้เองตามลำดับนี้) เพราะ `GET /v1/users/me` อ่านคอลัมน์นี้ — **ถ้า deploy Worker ก่อน แท็บ Profile จะโหลดไม่ได้ (500)** แอปรุ่นเก่ากับ Worker ใหม่ไม่พัง แอปรุ่นใหม่กับ Worker เก่าจะไม่มีปุ่มให้กด (ปุ่มรอคำตอบจาก Worker ก่อน)

**ขอความยินยอมใหม่ (migration 021):** คนที่เปิดแชร์ไว้ก่อนตกลงแค่ว่าเพื่อนจะเห็นที่ที่ใช้แอปล่าสุด ไม่ใช่ตำแหน่งตอนปิดแอป `npm run db:migrate` จึงปิด `shares_location` ของทุกคนหนึ่งครั้ง ให้แต่ละคนเปิดเองใหม่กับข้อความยืนยันใหม่ เพราะไฟล์ migration ต้องรันซ้ำได้ (database ที่เพิ่งเริ่มตารางติดตาม `schema_migrations`, เช่น production ครั้งแรก, รันทุกไฟล์อีกรอบ) การปิดนี้จึงผูกกับแถวในตาราง `data_migrations` และเกิดแค่ครั้งแรก ควรรัน migration และ deploy Worker (ที่ตอบ `sharesLocation` และไม่เก็บตำแหน่งตอนปิดแอปของคนที่ไม่ได้แชร์) ก่อนแอปรุ่นนี้ถึงมือผู้ใช้ ลำดับระหว่างสองอย่างนี้ไม่สำคัญ (Worker ใหม่ใช้แค่คอลัมน์จาก migration 020) ถ้าแอปรุ่นนี้เจอ Worker เก่า ตำแหน่งตอนปิดแอปจะถูกเก็บเสมอ และแอปจะรู้ว่าถูกปิดแชร์จากเครื่องอื่นก็ต่อเมื่อเปิดแอป

**แท็บของแอป:** Feed · Map · Profile · Upload · Settings (และ Log เฉพาะ build Debug ที่ Test action สร้าง)

**ภาษาของแอป:** ข้อความของแอปมีสองภาษาคืออังกฤษและไทย iOS เป็นผู้เลือกตามรายการภาษาของ iPhone (ภาษาอื่นได้อังกฤษ) แอปไม่มีสวิตช์เปลี่ยนภาษาในตัว แถว **App language** ในแท็บ Settings บอกภาษาที่ใช้อยู่และเปิดการตั้งค่า iOS ซึ่งเปลี่ยนภาษาเฉพาะของ Marauders ได้ที่ การตั้งค่า › แอป › Marauders › ภาษา คำแปลอยู่ใน `Marauders/Resources/Localizable.xcstrings` — วิธีเพิ่มข้อความและเทสต์ที่คุมอยู่ดูหัวข้อ *Localization* ใน [ARCHITECTURE.md](ARCHITECTURE.md)

**แท็บ Settings:** แถว App language (ด้านบน), เลือกภาษาที่ฟัง (22 ภาษา) และจัดการโมเดลภาษาที่ดาวน์โหลดไว้ (รวม Whisper base ที่ใช้ตรวจภาษาพูดของคลิปบนเครื่อง ผ่าน WhisperKit โดยเลือกช่วงที่มีเสียงพูดมากที่สุดมาตรวจ); ต้นทางที่พากย์ได้คืออังกฤษ สเปน และดัตช์ — ดู [deployment/AI_DUBBING.md](deployment/AI_DUBBING.md) ท้ายสุด (เฉพาะผู้ที่ล็อกอิน) คือหมวด **Account** ที่มีแถว **Delete Account**: ชีตบอกว่าจะลบอะไรบ้าง ขอให้ Apple ยืนยันตัวตน แล้วลบบัญชีทันที (ระหว่างลบปิดชีตไม่ได้) เสร็จแล้วแอปออกจากระบบบนเครื่องนี้และลบฟีดที่แคชไว้; ถ้าลบไม่สำเร็จจะแสดงข้อความเหนือปุ่มและกดใหม่ได้ (ต้องให้ Apple ยืนยันอีกครั้ง เพราะรหัสใช้ได้ครั้งเดียว) — ดู [ADR-011](docs/adr/011-account-deletion.md)

**แท็บ Profile:** เรียก `GET /v1/users/me` (Bearer) เพื่อโชว์รูปโปรไฟล์ + `@handle` + ประเทศ + จำนวนกำลังติดตาม / ผู้ติดตาม / คลิป และกริดคลิปที่ตัวเองอัปโหลด (แตะเพื่อเล่นวนซ้ำ) พร้อมปุ่มออกจากระบบ — แตะรูปเพื่อเปลี่ยนรูปโปรไฟล์ (ย่อภาพ ≤ 512px แล้ว `POST /v1/users/me/avatar`), แตะ handle เพื่อแก้ไข (`PATCH /v1/users/me`) และลบคลิปของตัวเองได้ด้วยการกดค้างที่คลิปหรือกดถังขยะตอนเล่น (ยืนยันก่อนลบ → `DELETE /v1/videos/:id`)

**รูปโปรไฟล์ (avatar):** ฟีดคืน `authorAvatarURL` (ของเจ้าของโพสต์) และโปรไฟล์คืน `avatarURL` — แสดงเป็นวงกลมมุมขวาล่างของคลิปแบบ TikTok (แตะเพื่อเปิดโปรไฟล์สาธารณะ) ถ้าไม่มีรูปจะแสดงวงกลมสีไล่เฉดพร้อมอักษรแรกของ handle

**Player ในฟีด:** ใช้ `AVPlayer` 3 ตัว (visible + เตรียมคลิปข้างเคียง) บน `UIScrollView` paging — ดู [ADR-001](docs/adr/001-feed-playback-dual-player.md) (ชื่อไฟล์ยังเป็น dual-player จากรุ่นแรก)

**โปรไฟล์สาธารณะต่อ `@handle`:** ทุกบัญชีมี `@handle` อัตโนมัติตอนสมัคร (`@user_<hex>`) แก้ไขได้ในแท็บ Profile แตะชื่อผู้เขียนหรือรูปในฟีดเพื่อเปิดโปรไฟล์สาธารณะของคนนั้นได้แบบไม่ต้องล็อกอิน (`GET /v1/users/<handle>`) — ฟีดใช้ `handle` ของเจ้าของเป็น `authorName`

**ความคิดเห็น:** *(ซ่อนอยู่ในแอปตอนนี้: `AppRuntimeConfiguration.showsComments` เป็น `false` นอก UI test ฟีดจึงไม่มีปุ่ม Comments เปิดคืนได้ด้วยการคืน `true` ข้างล่างคือสิ่งที่ปุ่มทำเมื่อเปิด)* ปุ่ม Comments บน rail ขวาของฟีดเปิดชีตความคิดเห็นของคลิปที่กำลังดู (ฟีดหยุดเล่นระหว่างเปิดชีตและเล่นต่อเมื่อปิด ยกเว้นผู้ใช้หยุดคลิปไว้เอง) ผู้เยี่ยมชมอ่านได้ แต่ต้องล็อกอินก่อนเขียน — ปุ่ม *Sign in to comment* จะปิดชีตแล้วเปิดหน้า sign-in เดียวกับที่ใช้ทั้งแอป (คลิปหยุดค้างอยู่หลังหน้า sign-in จนผู้ใช้กดย้อนกลับ ถ้า sign-in สำเร็จฟีดจะโหลดใหม่และเริ่มที่คลิปแรก ไม่ใช่คลิปที่กำลังจะคอมเมนต์) ผู้ที่ล็อกอินเขียนได้ไม่เกิน 500 ตัวอักษร (ระหว่างที่มีข้อความร่างค้างอยู่ ปัดชีตลงไม่ปิด ต้องกดปุ่ม ✕) และลบของตัวเองได้ด้วยการปัดแถวไปทางซ้าย (เจ้าของคลิปลบความคิดเห็นใดๆ ใต้คลิปของตัวเองได้) โหลดทีละ 30 รายการ ใหม่สุดก่อน ใต้ปุ่มแสดงจำนวนความคิดเห็นของคลิป (`commentCount` จากฟีด) และนับเพิ่ม / ลดทันทีเมื่อผู้ใช้โพสต์หรือลบ ความคิดเห็นที่คนอื่นเขียนจะขึ้นเมื่อโหลดฟีดใหม่ ถ้า Worker ยังไม่ส่งจำนวนมา ปุ่มจะเขียนว่า Comments แทน ยังไม่ได้ทำ: แปลความคิดเห็นบน iPhone ของผู้อ่าน, รายงาน/บล็อก

**ลำดับการ deploy ความคิดเห็น:** รัน `cd backend && npm run db:migrate -- --env <env>` (migration 017 สร้างตาราง `comments`) ก่อน แล้วค่อย `npm run deploy:<env>` Worker เพราะ route ใหม่ query ตารางนี้ แอปรุ่นใหม่กับ Worker เก่าไม่พัง แต่ชีตจะอ่านความคิดเห็นไม่ได้จนกว่าจะ deploy (ชีตขึ้น *This clip is no longer available.* ทุกคลิป เพราะ Worker เก่าตอบ 404 `not found`) — Jenkins ส่งแอปขึ้น TestFlight จาก `main` โดยไม่รอ Worker ส่วน Worker deploy ด้วยมือ (ดู [docs/ci-cd.md](docs/ci-cd.md)) จึงควร migrate และ deploy Worker ก่อนที่ build จาก `main` ที่มีฟีเจอร์นี้จะถึงผู้ทดสอบ

**ไลก์:** ปุ่มสายฟ้าบน rail ขวาของฟีด (เหนือปุ่ม Comments) กดแล้วสายฟ้าเปลี่ยนและจำนวนเปลี่ยนทันที จากนั้นใช้จำนวนที่ Worker ตอบกลับแทนค่าที่เดา ถ้าส่งไม่สำเร็จจะย้อนกลับเป็นค่าล่าสุดที่ Worker บอก กดรัวระหว่างรอ request จะส่งทีละ request และ request สุดท้ายเป็นตัวตัดสิน ผู้เยี่ยมชมเห็นจำนวนไลก์แต่การกดจะพาไปหน้า sign-in เดียวกับทั้งแอป (คลิปหยุดค้างหลังหน้า sign-in และเล่นต่อเมื่อผู้ใช้กดย้อนกลับ; sign-in สำเร็จแล้วฟีดโหลดใหม่ ต้องกดสายฟ้าอีกครั้ง) ฟีดส่ง `likeCount` กับ `likedByViewer` มากับทุกคลิป — `likedByViewer` เป็น `false` เสมอสำหรับ guest และถูกตัดสินจากคำขอที่ส่ง Bearer เท่านั้น (query ของฟีดเองยังเหมือนกันทุกคน) ไลก์ที่ผู้ใช้กดวางแยกจากรายการคลิป (ไม่แก้ `videos`) และยอมให้ข้อมูลที่ฟีดโหลดใหม่ทีหลังชนะ

**แตะสองครั้งเพื่อไลก์ (แบบ TikTok):** แตะคลิปสองครั้งเร็ว ๆ จะไลก์คลิปพร้อมสายฟ้าใหญ่เด้งขึ้นตรงจุดที่แตะ (เอียงเล็กน้อย ลอยขึ้นแล้วจางหายในหนึ่งวินาที ถ้าเปิด Reduce Motion จะแค่จางเข้าออก) แตะต่อเร็ว ๆ ได้สายฟ้าเพิ่มทุกครั้ง การแตะสองครั้งไม่ยกเลิกไลก์ (ยกเลิกได้ที่ปุ่มสายฟ้าเท่านั้น) และส่ง request ครั้งเดียวไม่ว่าจะแตะกี่ครั้ง ปุ่มสายฟ้าบน rail เป็นสายฟ้าเส้นขอบสีขาว (outline) จนกว่าจะไลก์ แล้วกลายเป็นสายฟ้าทึบสีทอง เด้ง และสั่นเบา ๆ ส่วนการแตะครั้งเดียวยังหยุด / เล่นคลิปเหมือนเดิม แต่จะรอ 0.3 วินาทีเพื่อดูว่ามีแตะที่สองตามมาหรือไม่ ผู้เยี่ยมชมที่แตะสองครั้งจะไปหน้า sign-in เหมือนกดปุ่มสายฟ้า

**ติดตาม (follow):** มุมล่างของรูปคนโพสต์บน rail ของฟีดมีปุ่ม "+" สีทอง (เครื่องหมายบวกสีเข้ม มีขอบขาวบาง) กดแล้วติดตามคนนั้นทันที ปุ่ม "+" กลายเป็นเครื่องหมายถูกครู่หนึ่งแล้วหายไป (และหายจากทุกคลิปของคนนั้น) ปุ่ม "+" ใช้ติดตามอย่างเดียว ถ้าจะเลิกติดตามต้องไปที่โปรไฟล์ คลิปของตัวเองไม่มีปุ่ม "+" ส่วนโปรไฟล์สาธารณะแสดงจำนวน *กำลังติดตาม* / *ผู้ติดตาม* / *คลิป* และปุ่ม **ติดตาม** สีทอง (กดแล้วเปลี่ยนเป็น **กำลังติดตาม** สีเทา กดอีกครั้งเพื่อเลิกติดตาม) ซึ่งไม่แสดงในโปรไฟล์ของตัวเอง แท็บ Profile แสดงจำนวนกำลังติดตามกับผู้ติดตามของตัวเอง และอัปเดตจำนวนกำลังติดตามทันทีหลังติดตามหรือเลิกติดตามโดยไม่ต้องโหลดใหม่ ผู้เยี่ยมชมที่กด "+" บนฟีดจะไปหน้า sign-in เหมือนกดไลก์ ส่วนการกดติดตามในโปรไฟล์จะเปิดหน้า sign-in ซ้อนบนโปรไฟล์ เมื่อ sign-in เสร็จจึงยังอยู่ที่โปรไฟล์เดิมและกดติดตามต่อได้ (ไม่มีการติดตามแทนผู้ใช้) กดแล้วเห็นผลทันที จากนั้นใช้จำนวนที่ Worker ตอบกลับ ถ้าส่งไม่สำเร็จจะย้อนกลับ request การติดตามออกไปทีละอันแม้จะต่างบัญชีกัน (ไม่งั้นจำนวน "กำลังติดตาม" ที่ Worker ตอบอาจขาดไปหนึ่ง) สิ่งที่ผู้ใช้ทำชนะข้อมูลที่ฟีดโหลดไว้ก่อน และโปรไฟล์ที่เริ่มโหลดหลังจาก Worker ตอบครั้งล่าสุดถือเป็นข้อมูลใหม่กว่า ซึ่งปุ่ม "+" ในฟีดก็ใช้ด้วย ฟีดส่ง `postedByViewer` กับ `authorFollowedByViewer` มากับทุกคลิป (`authorFollowedByViewer` เป็น `null` สำหรับคลิปที่ไม่มีบัญชีเจ้าของ ซึ่งติดตามไม่ได้ จึงไม่มีปุ่ม "+"; ทั้งคู่เป็น `false` สำหรับ guest และมาจาก query ที่สองซึ่งรันเฉพาะคำขอที่ส่ง Bearer query ของฟีดเองยังเหมือนกันทุกคน) **รายชื่อผู้ติดตาม / กำลังติดตาม:** แตะตัวเลข *กำลังติดตาม* หรือ *ผู้ติดตาม* บนแท็บ Profile หรือบนโปรไฟล์สาธารณะ จะเปิดหน้ารายชื่อซ้อนต่อจากหน้านั้น (สลับระหว่างสองรายชื่อได้ที่แถบด้านบน) เรียงใหม่สุดก่อน โหลดทีละ 30 รายการและโหลดหน้าถัดไปเมื่อเลื่อนใกล้ท้ายรายชื่อ แต่ละแถวแตะเพื่อเปิดโปรไฟล์ของบัญชีนั้น (กดย้อนกลับแล้วอยู่ที่รายชื่อเดิม) และมีปุ่ม **ติดตาม** / **กำลังติดตาม** ที่ใช้สถานะเดียวกับปุ่ม "+" ในฟีดและโปรไฟล์ทุกหน้า โดยแถวของตัวเองไม่มีปุ่ม และบัญชีที่เพิ่งเลิกติดตามยังค้างในรายชื่อจนกว่าจะโหลดใหม่ เหมือน TikTok รายชื่อมีไว้สำหรับผู้ที่ล็อกอิน: ผู้เยี่ยมชมเห็นแต่ตัวเลข ถ้าแตะจะเปิดหน้า sign-in ซ้อนบนโปรไฟล์ และเมื่อ sign-in เสร็จรายชื่อจะไม่เปิดขึ้นเอง ยังไม่ได้ทำ: ฟีดเฉพาะคนที่ติดตาม (Following)

**ลำดับการ deploy การติดตาม:** รัน `cd backend && npm run db:migrate -- --env <env>` (migration 019 สร้างตาราง `user_follows`) ก่อน แล้วค่อย `npm run deploy:<env>` เพราะ query ของโปรไฟล์ทั้งสองแบบนับผู้ติดตามจากตารางนี้ และฟีดของผู้ที่ล็อกอินก็ถามตารางนี้ — **ถ้า deploy Worker ก่อน โปรไฟล์จะตอบ 500 ทุกคำขอ และฟีดของผู้ที่ล็อกอินก็ตอบ 500** (ฟีดของ guest ยังใช้ได้) แอปรุ่นเก่ากับ Worker ใหม่ไม่พัง (ไม่รู้จัก field ใหม่ก็ข้ามไป และไม่ได้ส่ง Bearer ไปกับโปรไฟล์สาธารณะ) ส่วนแอปรุ่นใหม่กับ Worker เก่าจะไม่แสดงปุ่ม "+" ปุ่มติดตาม และจำนวนผู้ติดตาม เพราะ Worker เก่าไม่ส่ง field เหล่านี้มา

**ลำดับการ deploy ไลก์:** รัน `cd backend && npm run db:migrate -- --env <env>` (migration 018 สร้างตาราง `video_likes`) ก่อน แล้วค่อย `npm run deploy:<env>` เพราะ query ของฟีดนับไลก์จากตารางนี้ — **ถ้า deploy Worker ก่อน ฟีดจะตอบ 500 ทุกคำขอ** (ต่างจากความคิดเห็นที่พังแค่ชีต) แอปรุ่นเก่ากับ Worker ใหม่ไม่พัง (ไม่รู้จัก field ใหม่ก็ข้ามไป) ส่วนแอปรุ่นใหม่กับ Worker เก่าแสดงสายฟ้า 0 และกดแล้วย้อนกลับ (Worker เก่าตอบ `405` กับ PUT และ `400 invalid video id` กับ DELETE โดยไม่ลบอะไร)

ตัวอย่าง response ฟีด:

```json
{
  "items": [
    {
      "id": "uuid",
      "streamURL": "https://.../v1/media/videos/....mp4",
      "latitude": 13.7563,
      "longitude": 100.5018,
      "country": "TH",
      "authorName": "@marauders",
      "authorAvatarURL": "https://.../v1/media/avatars/....jpg",
      "caption": "Sunset over the river",
      "likeCount": 12,
      "likedByViewer": false,
      "commentCount": 3,
      "postedByViewer": false,
      "authorFollowedByViewer": true
    }
  ]
}
```

## Security notes (portfolio scope)

- `DATABASE_URL` เก็บใน **Wrangler secret** (แยกต่อ Worker) / `backend/.dev.vars.staging` และ `.dev.vars.production` (gitignore, แยกตาม environment) — ไม่ใส่ใน repo
- API validate query/body ฝั่ง Worker; อัปโหลดจำกัดชนิดไฟล์และขนาด  
- แอปโหลดวิดีโอผ่าน **HTTPS** เท่านั้น  
- **Auth:** Sign in with Apple → verify identity token ฝั่ง Worker → ออก JWT อายุ 1 วัน + refresh token อายุ 90 วัน (เก็บใน Keychain ทั้งคู่); อัปโหลดต้องมี Bearer token; เมื่อได้ `401` แอปแลก refresh token เป็นคู่ใหม่แล้วส่ง request เดิมซ้ำหนึ่งครั้ง ผู้ใช้ถูก sign out ก็ต่อเมื่อไม่มี refresh token ให้ลอง, Worker ไม่รับ refresh token หรือ request ที่ส่งซ้ำด้วย token ใหม่ยังถูกปฏิเสธ (การแลกที่ทำไม่ได้เพราะออฟไลน์ / `429` / `5xx` ไม่ทำให้ sign out)  
- **Dev login:** `/v1/auth/dev` ปิดอยู่จนกว่าจะตั้ง `DEV_LOGIN_SECRET` (ตอนนี้ตั้งที่ **production** เพราะแอปทุก build คุยกับ production; เมื่อสร้าง staging แล้วให้ตั้งเฉพาะ staging และลบของ production — route จะตอบ `404`) และฝั่งแอป compile เฉพาะ build Debug (`#if DEBUG`) กับ build สำหรับ Simulator (`#if targetEnvironment(simulator)` รวม Production) ส่วน build Production สำหรับเครื่องจริงไม่มี และเสนอปุ่มเฉพาะเมื่อคุยกับ host ที่ build กำหนด
- **Rate limiting:** sign-in (Apple/dev) จำกัด 30 ครั้ง/นาทีต่อ IP และอัปโหลด (วิดีโอ/รูปโปรไฟล์) 10 ครั้ง/นาทีต่อ user, อัปโหลดเสียงพากย์ AI, รายงานเสียงพากย์ และโพสต์คอมเมนต์อย่างละ 10 ครั้ง/นาทีต่อ user, ติดตาม / เลิกติดตาม 30 ครั้ง/นาทีต่อ user, รายงาน 30 ครั้ง/ชั่วโมงต่อ user, บล็อก / เลิกบล็อก 30 ครั้ง/นาทีต่อ user, เปิด / ปิดแชร์ตำแหน่ง 20 ครั้ง/นาทีต่อ user, ส่งข้อความแชท 30 ครั้ง/นาทีต่อ user, ส่งข้อความเสียงในแชท 10 ครั้ง/นาทีต่อ user, อ่านแชท (กล่องข้อความ จำนวนที่ยังไม่อ่าน รายการข้อความ เครื่องหมายอ่านแล้ว และการดึงไฟล์เสียงของข้อความเสียง รวมเป็นถังเดียว) 120 ครั้ง/นาทีต่อ user (นับในตาราง `rate_limit_counters` บน Neon แบบ atomic — คืน `429` + `Retry-After`); `/v1/*` (ยกเว้น `/v1/media/*`) มีชั้นแรกเป็น Cloudflare Rate Limiting binding ต่อ IP (route auth 30/นาที, อื่น ๆ 120/นาที) ช่วยกันต่อ PoP ด้วย

## Troubleshooting

| อาการ | แนวทาง |
|--------|--------|
| อัปโหลด 500 `storage write failed` | สร้าง R2 bucket ของ environment นั้น (`marauders-videos-staging` หรือ `marauders-videos`) แล้ว deploy Worker ใหม่ |
| ไม่พบ API URL ในแอป | ตรวจ build setting `MARAUDERS_API_BASE_URL` และ key เดียวกันใน Info.plist ของแอปที่ build (แท็บ Log ใน build Debug บอก host ที่ใช้อยู่) |
| ได้ฟีดว่างหรือ `404` / ล็อกอินไม่ได้ | ดู subtitle ของแท็บ Log (build Debug) ว่าแอปคุยกับ host ไหน — ตอนนี้ควรเป็น production ถ้าเป็น staging แปลว่าชี้ไป staging ที่ยังไม่ได้สร้าง (ตอบ `404`) หรือมี override แล้ว `curl <url>/health` |
| วิดีโอ seed จาก Google เล่นไม่ได้ | รัน `003_remove_google_seeds.sql` (bucket ตัวอย่าง 403) |
| `player failed` / `Cannot Open` | ลองคลิปสั้น MP4; ดูแท็บ **Log** ในแอป (build Debug) |

## Tests

| ชุดทดสอบ | คำสั่ง | หมายเหตุ |
|-----------|--------|----------|
| Backend (router, auth, SQL ที่สร้าง — ไม่ต่อ PostgreSQL จริง) | `cd backend && npm run test:feed` | ตามด้วย `npm run typecheck` |
| Backend dubbed audio cache/report | `npm run test:dubbed-audio` | ใน `backend/` |
| Backend dev login | `npm run test:dev-auth` | ใช้ `node:test` + fake users |
| Backend likes | `npm run test:likes` | ใน `backend/` ใช้ `node:test` + fake ของ Neon driver ตรวจ route like/unlike (auth, 404/401/429, ไม่นับซ้ำ) และ `likeCount` / `likedByViewer` ในฟีด |
| Backend follows | `npm run test:follows` | ใน `backend/` ใช้ `node:test` + fake ของ Neon driver ตรวจ route follow/unfollow (auth, handle ที่ใช้ไม่ได้, 404/401/422/429, ไม่นับซ้ำ), จำนวนผู้ติดตามกับ `followedByViewer` / `isViewer` ในโปรไฟล์ และ `postedByViewer` / `authorFollowedByViewer` ในฟีด (guest ไม่ถามเรื่องการติดตามเลย) รวมทั้ง `test/friendLocations.test.ts` ที่ตรวจ route แชร์ตำแหน่ง (ต้องติดตามกันและเปิดแชร์ทั้งสองฝ่าย, ผู้ที่ไม่แชร์ไม่เห็นใคร, 400/401/429) และ `test/followLists.test.ts` ที่ตรวจ route รายชื่อผู้ติดตาม / กำลังติดตาม (auth, handle กับ cursor ที่ใช้ไม่ได้, 404/401/429/500 ที่ไม่เผยข้อความของฐานข้อมูล, ลำดับกับหน้าถัดไป, `followedByViewer` / `isViewer`, และต้องมาก่อน route โปรไฟล์ที่รับทุกอย่างหลัง `/v1/users/`) SQL ของรายชื่อรันกับ PostgreSQL 18.3 ผ่าน PGlite 0.5.8 ด้วย Worker จริงแล้ว 13/13 ข้อ (ลำดับกับเวลาเท่ากัน, สามหน้าต่อกัน, cursor ของบัญชีที่เลิกติดตาม / เปลี่ยนชื่อ / ถูกลบ, เวลาห่างกัน 1 ไมโครวินาที, `followedByViewer` / `isViewer`, ความยาวรายชื่อเท่ากับจำนวนในโปรไฟล์, 404 กับ `@Alice` / `alice`) สคริปต์ที่ใช้เป็นของชั่วคราวและไม่ได้เก็บใน repo |
| Backend auth refresh | `npm run test:auth-refresh` | ใน `backend/` ใช้ `node:test` + fake ของ Neon driver และ fake ของการตรวจ Apple identity token ที่ไม่ติดต่อ Apple (59 เทสต์) ตรวจ refresh token: รูปแบบกับ hash ของ token, access token อายุ 1 วันกับ 30 วัน, statement ออก / หมุน / ยกเลิกทั้งตระกูล / ฐานข้อมูลพัง, route `POST /v1/auth/refresh` กับ `/v1/auth/signout` ผ่าน `worker.fetch` จริง (400, `401` ที่ body เดียวกันทุกกรณี, `500` ที่ไม่เคยเป็น `401`, `204` แม้เป็น token ที่ไม่รู้จัก, ไม่ต้องมี Bearer), rate limit `auth` ที่ใช้ร่วมกับ sign in, log ที่ไม่มี token หรือ hash, และ sign in ทั้งสอง route ทั้งแบบมีและไม่มี `supportsRefreshTokens` SQL ของการหมุน token รันกับ PostgreSQL 18.3 ผ่าน PGlite 0.5.8 แล้ว 9/9 ข้อ (ใช้ครั้งแรก, ใช้ซ้ำภายใน 60 วินาที, ใช้ซ้ำหลังจากนั้นแล้วยกเลิกทั้งตระกูล, หมดอายุ, ถูกยกเลิก, sign out) ส่วนการใช้ token เดียวกันสองครั้งพร้อมกันพิสูจน์ไม่ได้ เพราะ PGlite มีการเชื่อมต่อเดียว สคริปต์ที่ใช้เป็นของชั่วคราวและไม่ได้เก็บใน repo |
| Backend upload idempotency key | `npm run test:upload-idempotency` | ใน `backend/` ใช้ `node:test` + fake ของ Neon driver และ fake ของ R2 (20 เทสต์) ตรวจ header `Idempotency-Key` ของ `POST /v1/videos`: ค่าที่ไม่ใช่ UUID ได้ 400 ก่อนอ่านหรือเก็บอะไร, key ที่เก็บไว้แล้วได้ 200 พร้อมคลิปเดิมโดยไม่อ่าน body และไม่แตะ R2, key ใหม่ได้ 201, สองคำขอที่ใช้ key เดียวกันเหลือคลิปเดียว (ฝ่ายแพ้ลบไฟล์ของตัวเอง), key เป็นของบัญชีที่ส่งมา, lookup ที่ล้มได้ 500 โดยไม่เขียนอะไร, คำขอที่ไม่มี header ใช้เส้นทางเดิม, replay นับรวมใน rate limit ของ upload และ insert ที่ throw ต้อง lookup key ก่อนลบอะไร (เจอแถวของคำขอนี้เอง = commit ไปแล้ว ไฟล์อยู่และตอบ 201, เจอคลิปของคำขออื่น = ลบไฟล์ของตัวเองแล้วตอบ 200, ไม่เจอ = ลบไฟล์แล้วตอบ 500, lookup ล้มด้วย = ไฟล์อยู่และตอบ 500 โดยไม่เผยข้อความของฐานข้อมูล, ไม่มี key = ลบไฟล์โดยไม่ lookup) (ชุดนี้ไม่รัน SQL: migration 023 กับสอง statement นี้รันบน PGlite 0.5.8 / PostgreSQL 18.3 แล้ว 12 จาก 12 เคส ในสคริปต์ชั่วคราวที่ไม่เก็บใน repo) |
| Backend account deletion | `npm run test:account-deletion` | ใน `backend/` ใช้ `node:test` + fake ของ Neon driver, ของ R2, ของการตรวจ Apple identity token และ `fetch` ของ Apple ที่ไม่ออกนอกเครื่อง (170 เทสต์ นับจากการรันทั้งชุดวันที่ 2026-12-10 โดยสามเทสต์เพิ่มมากับโพสต์รูป) ตรวจ client ของ Apple (client secret ที่ลงชื่อด้วย ES256 อายุ 5 นาที, คำขอ token / revoke, ชนิดของความล้มเหลว), แผนไฟล์ใน R2 ต่อคลิป (คลิปธรรมดา, HLS ทั้ง prefix, ลบทีละไม่เกิน 1,000 key, ลองซ้ำ 3 ครั้ง), คำสั่ง SQL (ลบทั้งหมดในคำสั่งเดียว), handler (body, บัญชีที่ไม่มีแล้ว ซึ่งตอบ 204 ทันทีแล้วเพิกถอนสิทธิ์ของรหัสที่ส่งมาแบบพยายามเต็มที่ โดย Apple ล้มก็ยังตอบ 204, เพดาน 17 คลิป (เดิม 18 ก่อนงานข้อความเสียง) กับการนับจำนวนการเรียกต่อ request ที่ล้มเมื่อเพดานสูงเกินงบที่เหลือให้ลองซ้ำ หรือเมื่อจำนวนที่การลบเรียกจริงไม่เท่า `FIXED_CALLS = 11` บวก 2 ต่อคลิป (ลดเพดานอย่างเดียวยังผ่าน), ไฟล์เสียงของข้อความเสียงทั้งสองทิศ (อ่านรายการแล้วลบในคำสั่งเดียว เพดาน 1,000 ไฟล์ที่ไม่ปฏิเสธการลบ ส่วนที่เหลือถูกนับใน log และรายการที่ล้มได้ `500` ก่อนติดต่อ Apple), ลำดับ Apple → ไฟล์ → แถว, บัญชี `dev:` ที่ข้าม Apple, bucket / database ล้ม, ไม่มี code token หรือกุญแจรั่วใน response และ log) และ router (401, ครั้งที่ 6 ในชั่วโมงเดียวได้ 429, `POST` ยัง 405) |
| Backend report / block | `npm run test:moderation` | ใน `backend/` ใช้ `node:test` + fake ของ Neon driver และ fake ของการตรวจ Apple identity token ที่ไม่ติดต่อ Apple (139 เทสต์ ใน 27 suite) ตรวจ hidden rule ในทุก statement ที่เปลี่ยน (ผู้ดูถูก bind ในทุกกลุ่ม `NOT EXISTS`, guest ใช้ค่า null, กฎอยู่ก่อน `ORDER BY` / `LIMIT`), `POST /v1/reports` (ทุก status, รายงานซ้ำ, เป้าหมายของตัวเอง, เป้าหมายที่ถูกซ่อนด้วยการบล็อก, `alsoBlock` สำเร็จทั้งคู่หรือไม่ทำเลย, หมายเหตุ 300 ตัวอักษรนับเป็น code point, เพดาน 4 KiB), route บล็อกกับรายการที่บล็อก, การปฏิเสธ follow / like / comment ระหว่างสองบัญชีที่บล็อกกันอยู่ และการตรวจ deny list ตอน sign in (`403`, database ล้มเป็น `500` ไม่เคยเป็น `401`, `/v1/auth/dev` กับ `/v1/auth/refresh` ไม่ตรวจ) ส่วนสคริปต์ `npm run reports` ถูกเทสต์ใน `test/scripts/reports.test.mjs` ซึ่งรันอยู่ใน `npm run test:scripts` (ไม่เขียนอะไรก่อนพิมพ์ phrase, ลำดับ deny row → ไฟล์ → แถว, ลบไฟล์พังก็เก็บแถวไว้, `remove` ปฏิเสธรายงานของคน) SQL รันกับ PostgreSQL 18.3 ผ่าน PGlite 0.5.8 แล้ว 201 จาก 201 ข้อ (สคริปต์ที่ใช้เป็นของชั่วคราวและไม่ได้เก็บใน repo) |
| Backend chat | `npm run test:chat` | ใน `backend/` ใช้ `node:test` + fake ของ Neon driver และ fake ของการตรวจ Apple identity token ที่ไม่ติดต่อ Apple (ทุกไฟล์ใน `test/chat/`; จำนวนเทสต์ดู [ADR-014](docs/adr/014-chat-with-translation.md) หัวข้อ Verification) ตรวจกฎข้อความ (1–1,000 code point), กฎที่ต้องติดตามกันและกัน, การบล็อกทั้งสองทิศ, การเลิกติดตาม, การแบ่งหน้าแบบ `before` และ `after`, การส่งซ้ำด้วย `clientId` เดิม, hidden rule ในทุก statement (ผู้ดูถูก bind ในทุกกลุ่ม `NOT EXISTS`), scope ของ rate limit (`chat-send`, `chat-read`) และ `followsViewer` ในโปรไฟล์ กับข้อความเสียงอีกสามไฟล์: `voiceSend.test.ts` (ตารางตรวจของ route ส่ง, ขนาด request ที่ 1.25 MiB, ไฟล์เสียงลง R2 ก่อน statement, ลบไฟล์เมื่อไม่มีข้อความชี้ถึงและเก็บไว้เมื่อไม่รู้ผล, rate limit `chat-voice-send`), `voiceAudio.test.ts` (route ฟังเสียง: header, `Range` กับ `HEAD`, `404` สองแบบ (ไม่เจอคน / ไม่เจอข้อความ) กับ hidden rule ใน statement, กุญแจที่ไม่หลุดใน response และ log, และ `/v1/media/chat-audio/` ที่ตอบ `400`) กับ `voiceReads.test.ts` (`voice` ในรายการข้อความ กล่องข้อความ และคำตอบของการส่ง กับ `findChatAudio`) ส่วน `test/scripts/migrations.test.mjs` (รันใน `npm run test:scripts`) ล็อกข้อความของ migration 025 ไว้ (ตารางที่แต่ละ key ชี้ไป, `REFERENCES` ทั้งสี่ที่เป็น cascade และ index ทั้งสาม) และของ 026 (ห้า statement ตามลำดับ ตรงตัวอักษร ไม่มี `DROP TABLE` / `DROP COLUMN` / `DELETE` / `UPDATE` และมาต่อจาก 025) ชุดนี้ไม่รัน SQL: SQL ของแชทข้อความตัวอักษรรันกับ PostgreSQL 18.3 ผ่าน PGlite 0.5.8 แล้ว 77 จาก 77 ข้อ (สคริปต์ที่ใช้เป็นของชั่วคราวและไม่ได้เก็บใน repo; ไม่ครอบคลุม Neon จริง, สองคำขอที่มาพร้อมกัน และ HTTP route; ADR-014 หัวข้อ The SQL on PostgreSQL) ส่วน SQL ของข้อความเสียงกับ migration 026 **ยังไม่ได้รันบน PGlite** (ADR-015 หัวข้อ The SQL on PostgreSQL) |
| Backend ready for sex | `npm run test:ready-for-sex` | ใน `backend/` ใช้ `node:test` + fake ของ Neon driver (13 เทสต์) ตรวจ `PATCH /v1/users/me` กับ `readyForSex` (เปิด ปิด เปลี่ยนแค่ handle ทั้งสองอย่างใน statement เดียว ค่าที่ bind, `409`, ค่าที่ไม่ใช่ boolean ได้ `400` โดยไม่รัน statement และไม่สะท้อนค่ากลับ, `401`, `500` ที่ไม่เปิดเผยรายละเอียด) กับ `readyForSex` ใน `GET /v1/users/me` และ `GET /v1/users/<handle>` — ไม่รัน SQL จริง |
| Backend photo posts | `npm run test:photo-upload` | ใน `backend/` ใช้ `node:test` + fake ของ Neon driver และ fake ของ R2 (35 เทสต์) ตรวจ `POST /v1/videos` แบบรูป (JPEG 1–10 รูป ไม่เกิน 8 MB ต่อรูปและ 40 MB ต่อโพสต์ ตรวจจากไบต์แรกของไฟล์ เก็บทีละรูป ล้มกลางทางแล้วลบที่เขียนไปแล้ว replay ด้วย `Idempotency-Key`) `photoURLs` ในทุก statement ของฟีด การเสิร์ฟ `photos/…` ที่ `/v1/media/` และการลบรูปทุกรูปตอนลบโพสต์ (ชุดนี้ไม่รัน SQL จริง; SQL ของ migration 028 กับ statement ทุกตัวที่แตะ `photo_urls` รันกับ PostgreSQL 19.0 ผ่าน PGlite 0.6.3 แล้วเมื่อ 2026-12-10 ผ่าน 78 จาก 78 ข้อ รวม 028 รันซ้ำแล้วเหลือ `feed_videos_photo_urls_check` ตัวเดียว, Worker เก่าบนสคีมาใหม่ และ Worker ใหม่บนสคีมาเก่า; สคริปต์ที่ใช้เป็นของชั่วคราวและไม่ได้เก็บใน repo; ไม่ครอบคลุม Neon จริงและ HTTP route) |
| Backend comments | `npm run test:comments` | ใน `backend/` ใช้ `node:test` ตรวจการ normalize ข้อความและภาษาของความคิดเห็น กับ route จริง (`worker.fetch`) ที่ใช้ fake ของ Neon driver: การยืนยันตัวตน, validation, ขนาด request สูงสุด 16 KiB (ทั้งความยาวที่ประกาศและ body ที่ทยอยส่งมา), status code, ข้อความ SQL ของแต่ละ statement (ล็อกไว้ทั้งก้อน แก้ SQL แล้วต้องแก้เทสต์ตาม) กับค่าที่ bind และสิ่งที่ log เมื่อฐานข้อมูลผิดพลาด (SQLSTATE กับข้อความของฐานข้อมูล ไม่มีข้อความคอมเมนต์) รวมทั้ง `commentCount` ในทุก query ที่ list คลิป (ไม่ได้รัน SQL บน Postgres จริง) |
| Backend อื่น ๆ | `node backend/scripts/test-upload.mjs`, `test-audio-assessment.mjs` | ไม่มี npm script รันด้วย `node` ตรง ๆ |
| iOS unit tests (Swift Testing, `MaraudersTests`) | `cd Marauders-ios && bundle exec fastlane test` หรือ `xcodebuild test -scheme "Marauders Production" -only-testing:MaraudersTests -destination ...` | fastlane ใช้ `SIMULATOR_DESTINATION` (ค่าเริ่มต้น iPhone 17) |
| iOS UI tests (`MaraudersUITests`) | รันจาก Xcode / `xcodebuild test` | ใช้ launch argument `UITEST` กับ feed จำลอง (`UITEST_GUEST` เริ่มแบบยังไม่ล็อกอิน, `UITEST_REJECTED_SESSION` จำลอง session ที่ Worker ตอบ 401; ข้อความเสียงมี launch argument ของตัวเองอีกห้าตัวกับตัวอัดเสียง ตัวเขียนข้อความ และตัวอ่านออกเสียงจำลอง — ดู [ARCHITECTURE.md](ARCHITECTURE.md)) |

## CI/CD

`Jenkinsfile` (agent macOS): Checkout → `bundle install` → resolve Swift packages → Deploy to TestFlight (`fastlane beta`, เฉพาะ `main`) ขั้น **Unit tests** และ Coverage report ถูก comment ปิดชั่วคราวใน Jenkinsfile (ให้ TestFlight build เร็ว) รายละเอียด: [docs/ci-cd.md](docs/ci-cd.md) (แผนภาพในนั้นยังแสดงขั้น Unit tests/Archive ซึ่งไม่ตรงกับ Jenkinsfile ปัจจุบัน)

## Roadmap (ideas)

- [x] Sign in with Apple + จำกัดอัปโหลดต่อ user  
- [x] เลือกประเทศตอน login  
- [x] Rate limiting ที่ Worker  
- [x] โปรไฟล์สาธารณะต่อ `@handle` (แก้ไขได้)  
- [x] ความคิดเห็นใต้คลิป (อ่าน / เขียน / ลบ)  
- [x] Like (ปุ่มสายฟ้า + จำนวนไลก์บนฟีด)  
- [x] ติดตาม (ปุ่ม "+" บนรูปคนโพสต์, ปุ่มติดตามในโปรไฟล์, จำนวนผู้ติดตาม / กำลังติดตาม)  
- [x] แชร์ตำแหน่งกับคนที่ติดตามกัน (เปิดเอง, ต้องแชร์ทั้งสองฝ่าย, แสดงบนแผนที่)  
- [x] รายชื่อผู้ติดตาม / กำลังติดตาม (แตะตัวเลขในโปรไฟล์, ปุ่มติดตามในแต่ละแถว)  
- [x] รายงานและบล็อก (คลิป / ความคิดเห็น / คน, หน้า Blocked accounts, เจ้าของจัดการด้วย `npm run reports`, deny list ของ Apple ID)
- [ ] Guideline 1.2 ส่วนที่เหลือ: กรองเนื้อหาก่อนโพสต์ และข้อมูลติดต่อที่เผยแพร่ (ADR-013 บอกว่ายังไม่ครบ)
- [ ] ฟีด Following  
- [x] ซ่อนแท็บ Log และปุ่ม View Log ใน build Production  
- [x] Jenkins → TestFlight  
- [ ] เปิด unit test stage ใน CI อีกครั้ง + `npm run typecheck`  

## คลิปของตัวเองในฟีด

`GET /v1/feed` และ `GET /v1/map/clips` ตอบรายการชุดเดียวกัน ไม่กรองคลิปของผู้ดูออกอีกแล้ว คลิปที่เพิ่งอัปโหลดอยู่บนสุดของฟีด (หลังมีรายงานและบล็อก ฟีดซ่อนคลิปที่ผู้ดูรายงานไว้และคลิปของบัญชีที่บล็อกกันอยู่ แต่คลิปของตัวเองไม่เคยถูกซ่อน) และแอปเลื่อนไปที่คลิปนั้นให้หลังอัปโหลด การลบคลิปจากโปรไฟล์จะเอาคลิปนั้นออกจากฟีด แผนที่ และแคชด้วย ถ้าส่ง Bearer ที่ไม่ถูกต้องยังคืน 401 และคำตอบยังมี `viewerID` เพราะแอปรุ่นตั้งแต่ commit `8d3657d` จนถึงก่อนการแก้นี้ปฏิเสธฟีดของผู้ที่ล็อกอินที่ไม่มีค่านี้

**ลำดับการ deploy:** deploy Worker อย่างเดียวก็ทำให้แอปที่ติดตั้งอยู่แล้วเห็นคลิปตัวเอง (`cd backend && npm run deploy:<env>` ซึ่งรัน `npm test` ทั้งชุดให้เองก่อน) ไม่ต้อง migrate ฐานข้อมูลและไม่ต้องตั้ง secret ใหม่ แอปรุ่นใหม่กับ Worker เก่าไม่พัง แต่คลิปตัวเองจะยังไม่ขึ้นจนกว่าจะ deploy (ข้อนี้เป็นของการแก้เรื่องคลิปตัวเองตอนนั้น: Worker รุ่นที่มีรายงานและบล็อกต้องรัน migration 024 ก่อน deploy ไม่งั้นฟีดตอบ `500` — ดู [deployment/README.md](deployment/README.md))

**แคชเริ่มต้นของแอป** (`FeedStartupCache` สูงสุด 2 คลิป อายุ 6 ชั่วโมง) ถูกสร้างตอนที่ฟีดยังไม่มีคลิปตัวเอง ในการเปิดแอปแบบมีแคช คลิปที่แคชไว้จะขึ้นก่อน (แสดงข้อมูลสดจากเซิร์ฟเวอร์) แล้วคลิปอื่นต่อท้าย ดังนั้นคลิปล่าสุดของตัวเองอาจไม่อยู่บนสุดจนกว่าแคชจะหมดอายุ

## สถานะ "พร้อมมีเพศสัมพันธ์" บนโปรไฟล์

สวิตช์เดียวบนโปรไฟล์ของตัวเอง (ใต้ประเทศ) ปิดอยู่จนกว่าเจ้าของโปรไฟล์จะเปิดเอง ขณะเปิดอยู่ ทุกคนที่เปิดโปรไฟล์นั้นเห็นบรรทัด "พร้อมมีเพศสัมพันธ์" สีทองใต้ประเทศ รวมถึงคนที่ยังไม่ล็อกอิน และใต้สวิตช์มีข้อความบอกเจ้าของว่าทุกคนที่เปิดโปรไฟล์เห็นสถานะนี้ เก็บเป็นคอลัมน์ `app_users.ready_for_sex` (migration 027, `BOOLEAN NOT NULL DEFAULT false`) ส่งมากับ `GET /v1/users/me` และ `GET /v1/users/<handle>` และเปลี่ยนด้วย `PATCH /v1/users/me` `{ readyForSex: true | false }` (ส่งแค่คีย์นี้ได้ ไม่ต้องส่ง handle) แอปแสดงค่าใหม่ทันทีแล้วใช้ค่าที่ Worker ตอบ ถ้าล้มเหลวจะสลับกลับและขึ้น alert "เปลี่ยนสถานะไม่สำเร็จ"

**ลำดับการ deploy:** migration 027 → Worker → แอป (TestFlight) แต่ละขั้นเป็นคำสั่งแยกของเจ้าของ ถ้า deploy Worker ก่อน migration ทุกหน้าโปรไฟล์ตอบ `500` (ทั้ง `GET /v1/users/me`, `GET /v1/users/<handle>` และ `PATCH /v1/users/me` แม้เปลี่ยนแค่ handle เพราะ statement ระบุคอลัมน์ใหม่) แต่ฟีด แผนที่ แชท และการล็อกอินไม่เกี่ยว แอปรุ่นเก่ากับ Worker ใหม่ไม่พัง (แอปเก่าไม่ส่งและไม่อ่านคีย์นี้) ส่วนแอปรุ่นใหม่กับ Worker เก่า `PATCH` ได้ `400` และขึ้น alert เดียวกัน สองขั้นแรกทำแล้วเมื่อ 2026-12-10 (สถานะดูที่แถว **โปรไฟล์** ในตารางฟีเจอร์ด้านบน) ขั้นที่เหลือคือ push และ TestFlight build ซึ่งรอคำสั่งของเจ้าของ

**ยังไม่ได้ตรวจ / ยังไม่ได้ตัดสินใจ:** SQL บน PostgreSQL จริงตรวจได้แค่บางส่วน (2026-12-10): migration 027 รันบน production สำเร็จ และ `SELECT` ของโปรไฟล์สาธารณะที่ระบุ `ready_for_sex` ผ่านการ plan กับ database จริง (handle ที่ไม่มีอยู่ตอบ `404` ไม่ใช่ `500`) ส่วน `UPDATE` ของ `PATCH` กับ `SELECT` ของ `GET /v1/users/me` ยังไม่เคยรันบน PostgreSQL จริง (เทสต์ตรวจข้อความ statement และค่าที่ bind บน fake) จนกว่าบัญชีจริงจะเปิดสวิตช์ และเรื่องที่ต้องตัดสินใจก่อนส่ง App Review: ข้อ 1.1.4 ของ App Review Guidelines กับคำตอบ age rating, แอปไม่ถามอายุแต่การแชร์ตำแหน่งเปิดให้ทุกคนที่ติดตามกัน, และต้องใส่สถานะนี้ใน App Privacy กับ privacy policy ไหม (PDPA มาตรา 26 และ GDPR มาตรา 9 นับข้อมูลเรื่องเพศเป็นข้อมูลอ่อนไหว)

## License

Private portfolio project — ปรับ license ตามต้องการก่อนเปิด public repo
