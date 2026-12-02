# THE FOUR BLUES — Technical Research & Architecture Notes

- **Game:** THE FOUR BLUES
- **PlaceId:** `18602137041` (Landing URL: `17288077662`)
- **GameId (Universe):** `5914507672`
- **PlaceVersion:** `1308` (`BuildLabel: Build 2`)
- **Creator:** Group `FOUR BLUES` (`CreatorId: 34223726`)
- **Tanggal Riset:** `2026-11-26` (metode inspeksi *read-only* terhadap struktur client, module shared, remote, dan state live)

---

## 1. Struktur Proyek & Modul Client

| Lokasi | Jumlah / Isi Utama |
| --- | --- |
| `ReplicatedFirst.Loading` | Preloader sprite/animasi & transisi `TeleportGui` (`DeepCover`). Menunggu `LocalPlayer:GetAttribute("Loaded") == true` dan `PlayerLoaded`. |
| `ReplicatedStorage.Modules.Shared` | Modul shared client-server: `Network`, `PacketNetwork`, `CombatSettings`, `DamageCalculator`, `Mouse`, `Projectiles` (+ `Simulation`), `QuestService`, `QuestlineData`, `QuestConstants`, `QuestObjectiveKinds`, `HuntOrders`, `StyleData` (12), `FruitData` (10), `Velocity`, `MarkerService`, dll. |
| `ReplicatedStorage.Modules.Client` | Utilitas client: `ClientData`, `ClientStartup`, `FlightController`, `TargetLock`, `MoveIntent`, `DeviceProfile`, `Guidance`, `SmartBoneController`, dll. |
| `ReplicatedStorage.Remotes` | `173` remote global (RemoteEvent, RemoteFunction, UnreliableRemoteEvent, BindableEvent). |
| `StarterPlayerScripts.MainPlayer` | `149` ModuleScript client (`EventHandler`, `OceanHandler`, `QuestFastTravelController`, `QuestReachLocationTracker`, `AutoWalkControl`, `TierReport`, `PerformanceProbe`, `PerfCapture`, `EnemyFatigueBar`, dll.). |
| `StarterCharacterScripts.MainClient` | Controller per-karakter (`ClientProfile`, `EventHandler`, `InputHandler`, `Heartbeat`, `FallHandler`, `ActionLockClient`, `MovementFreeze`, `ClientMomentum`, `ClientStats`, `JumpFatigue`, `QTE`, `InputBlockReport`, dll.). |
| `Character.CharacterHandler.Remotes` | `30` remote aksi per-karakter yang dibuat oleh server script `CharacterHandler`. |
| `PlayerGui.MainGui` | `192` ModuleScript UI (`ProximityInteract`, `DialogueHandler`, `Menu.Quests`, `Menu.Inventory`, `QuestHud`, `QuestQuickActions`, `CooldownHandler`, `FruitInput`, `GroundTelegraph`, `BossStagger`, `FastTravel`, `MissionHUD`, `BountyBoard`, dll.). |
| `Workspace` | `Entities` (player + mob/boss), `Map.Regions` (12 region), `Markers`, `WorldFruits`, `QuestProps`, `HarbourBoards` (`HuntOrderBoard`), `Missions`, `CombatLogCorpses`, `Destructibles`, `WeatherEvents`. |

---

## 2. Audit Integritas Client, Telemetry, & Batas Validasi Server

### 2.1 Pemeriksaan Listener Runtime Client
Hasil inspeksi koneksi runtime pada sesi client aktif:
- `Humanoid` property watchers (`WalkSpeed`, `JumpPower`, `JumpHeight`, `HipHeight`, `Changed`): **0 listener Lua permanen** (`MovementFreeze` hanya memasang watcher sementara saat cutscene/dialogue/tutorial).
- `HumanoidRootPart.ChildAdded`: **0 listener**.
- `HumanoidRootPart.Changed`: **0 listener Lua** (`44` koneksi internal C/engine).
- `LogService.MessageOut` & `ScriptContext.Error`: **0 listener Lua**.
- `ReplicatedStorage.Remotes.ChildAdded`: **0 listener**.
- `RunService` (`Heartbeat`, `RenderStepped`, `Stepped`, `PostSimulation`, `PreSimulation`, `PreRender`): seluruh koneksi terpetakan ke modul gameplay, HUD, VFX, `OceanHandler`, `Projectiles.Simulation`, `MarkerService`, dan `Heartbeat` (regen Geppo/LightFlight).

### 2.2 Bootstrap, Telemetry, & Modul Sensitif
- **Startup Kick:** `MainPlayer`, `MainClient`, dan `MainGui` hanya memanggil `LocalPlayer:Kick("Failed to load shared modules. Please rejoin.")` bila `ReplicatedStorage.Modules.Shared.Globals` gagal di-require setelah 6 retry × 20 detik.
- **`ReplicatedStorage.ServerInformation`:** Menyimpan nilai informasi server (`ExpectedMainGuiCount = 764`, `ExpectedMainPlayerCount = 496`, `ExpectedModulesCount = 23476`, `Build = 2`, `Place = "FOUR BLUES"`, `SeaLevel = -1`). Counter expected tidak direferensikan oleh script client sebagai pemeriksaan integritas.
- **Telemetry Grafis & Performa:** `TierReport`, `PerformanceProbe`, `PerfCapture`, `FrameProfilerEvent`, dan `ShopTelemetry` digunakan untuk metrik FPS/CPU/GPU dan analitik toko. `TierReport.sample` menjeda sampling 10 detik saat perpindahan HRP kuadrat `> 22500` (>150 stud/frame) agar transisi/fast-travel tidak merusak rata-rata frametime.
- **Lock Gameplay:** `MovementFreeze` dan `ActionLockClient` hanya mengunci gerak/aksi selama status `InCutscene`, `InDialogueHandler`, `InDialoguePopup`, `AutoWalkActive`, `Busy`, `ChoosingFaction`, `FactionSelectionPending`, atau whitelist `AllowedActions`.
- **`InputBlockReport`:** Hanya mencetak `warn` lokal jika input serangan tertahan oleh `ServerState` atau lock attribute selama `>= 15` detik.
- **Tool Admin/Tester:** `AdminGate`, `TesterPanel`, `QuestManager`, `FlightController` (`FlightController_Start`, `FlightController_ToggleRequest`), dan `CmdrClient` di-gate oleh atribut khusus dan otorisasi server.
- **`Executor` & `ExecutorRequest`:** Terdaftar di `Network.Start`, tetapi tidak memiliki listener atau pemanggil di script client reguler.

### 2.3 Validasi & Callback Server-Side yang Terkonfirmasi
1. **`RequestCFrame` (`RemoteFunction`, Server → Client):** Dipanggil server dengan `(serverTime, delayBuf, mouseMode)`, menunggu kompensasi latensi `math.max(delay - latency * 3, 0)`, lalu client mengembalikan `buffer` biner:
   - `18` byte: `HRP.Position` (`3 × f32`) + `LookVector * 10000` (`3 × i16`)
   - `30` byte (jika mode mouse aktif): tambahan `MousePosition` (`3 × f32`)
2. **`RequestInstanceCFrame` (`RemoteFunction`, Server → Client):** Mengembalikan `buffer` 18 byte (`Position` + `LookVector`) untuk sebuah `BasePart`.
3. **`RequestMouse` (`RemoteFunction`, Server → Client):** Divaildasi langsung di `ReplicatedStorage.Modules.Shared.Mouse`:
   - Mengecek `Concealment.IsConcealedFrom(target, player)`.
   - Menolak `NaN` (`v1.Magnitude ~= v1.Magnitude`).
   - Memvalidasi jarak `(targetPos - hrpPos).Magnitude <= range` (menolak dan mencetak warning server bila melebihi batas).
4. **`CharacterHandler.Remotes.Fall`:** Dilaporkan dari `MainClient.FallHandler` jika `HRP.Velocity.Y <= -20` dan akumulasi jatuh `> 0.5` detik.
5. **Otoritas Server:** `CharacterHandler` (server script), `Projectiles.Simulation` (sweep hitbox server), `QuestService` (cabang server memvalidasi `DataManager` profile/level/cooldown/inventory), serta penalti `CombatLog` (`CorpseLifetime = 30s`, penalti `10%` Beli minimum `25` Beli).

---

## 3. Sistem Combat

### 3.1 Transport Jaringan & Paket Biner
- `ReplicatedStorage.Modules.Shared.PacketNetwork` melakukan batching event frekuensi tinggi (`ServerToClient`, `Velocity*`, `Cooldowns`, `VectorCooldowns`, `RecastTimer`, `Indicators`, `DestructionEffects`) lewat `ReliableEventPackets` / `ClientEventPackets`, serta efek visual lewat `ReliableEffectsPackets` / `ClientEffectsPackets` menggunakan `buffer` + tabel referensi.
- `MainClient.EventHandler` menghubungkan seluruh event `Velocity*` (`Dash`, `Soru`, `Lunge`, `UpLunge`, `Curve`, `Geppo`, `LookVector`, `RightVector`, `ClientDragVelocity`), `ControlledVelocity`, `CreaturePush`, `Ragdoll`, `QTE`, `ResolveQTE`, `QTEKeys`, `ParryIndicator`, dan `SkillDenied`.

### 3.2 Katalog Remote Per-Karakter (`CharacterHandler.Remotes`)

| Remote | Tipe | Keybind Default | Parameter Client → Server |
| --- | --- | :---: | --- |
| `Attack` | `RemoteEvent` | `LMB` / `R2` | Press: `(true, isSprinting, isJumpAttack, mouseTargetOrNil, isShiftlocked, strafeDirOrNil, soruTargetEntityIdOrNil)`<br>Release: `(false)` |
| `Toolbar` | `RemoteEvent` | `1`–`9`, `0`, `-`, `=`, `Z`/`X`/`C` | `("Equip", itemId, isMidair, moveKey, isShiftlocked, isHoldingM2)`<br>`("Released", itemId, isMidair)`<br>`("Attack", true, isSprinting, isJumpAttack)` / `("M1", false)`<br>`("FruitKey", key, mode, isMidair, moveKey, isShiftlocked)`<br>`("FruitSurge")`, `("FruitForm")`<br>`("Loadout", ...)`, `("SetVanity", ...)`, `("SetItemLocked", ...)` |
| `M2` | `RemoteEvent` | `RMB` / `L2` | `(isPressed, ...)` |
| `Critical` | `RemoteEvent` | `R` / `ButtonY` | Press (`Idle`/`Scoping`/`Crouching`): `(true, ...)` / Release: `(false)` |
| `Block` | `RemoteEvent` | `F` / `L1` | Block & timing Parry |
| `Dodge` | `RemoteEvent` | `G` | Spot Dodge |
| `Dash` | `RemoteEvent` | `Q` / `ButtonB` | `(hasCloudscapeBool)` (mengaktifkan Soru jika item `"Soru"` dimiliki & off-cooldown) |
| `Soru` / `Lunge` / `Geppo` | `RemoteEvent` | `Q` / `Space` | Aksi mobilitas lanjutan (disinkronkan dengan `Velocity*`) |
| `Emission` | `RemoteEvent` | `RMB` (saat attacking/skill/scoping) | Advanced Armament emission |
| `Buso` | `RemoteEvent` | `H` (tahan & lepas) | `("Awaken")` atau `(tierString)` (`"1"`–`"3"`, atau `"1"`–`"4"` dengan `"Full Body Hardening"`) |
| `Ken` | `RemoteEvent` | `Z` | `("Awaken")`, `()`, atau `("1" \| "2" \| "3")` |
| `Conqueror` | `RemoteEvent` | `K` | `("Awaken")` atau `("Cast", isMidair)` |
| `Weapon` | `RemoteEvent` | `E` / `ButtonX` | Toggle sheathe / unsheathe |
| `Execute` / `Carry` / `Revive` | `RemoteEvent` | `B` / `V` / `N` | Grip, angkat, atau revive target downed |
| `Meditate` / `Crouch` / `Sprint` / `Scope` / `Swim` | `RemoteEvent` | `M` / `LCtrl` / `LShift` | Kontrol stance, sprint, sniper scope, dan renang |
| `Equipment` | `RemoteFunction` | Menu Inventory | `(true, itemId, handle)` / `(false, piece)` |
| `Misc` | `RemoteEvent` | QTE / Mount | `("QTE", name)`, `("QTEKey", name, keyChar)`, `("Mount")`, `("WingFlap")` |

Remote combat global di `ReplicatedStorage.Remotes`: `Cooldowns`, `VectorCooldowns` (`1=Emission`, `2=Dodge`, `3=Critical`, `4=SprintAttack`, `5=Delay`, `6=Dash`), `RecastTimer`, `Indicators`, `DamageDealt`, `BossFightStarted`, `BossFightEnded`, `StatusEvent`, `ParryTrainer`, `RequestStatIncrement`.

### 3.3 State Machine, Formula Damage, & Indikator Combat
- **18 Client States** (`MainClient.ClientProfile.Player.*`): `Idle`, `Sprinting`, `Dashing`, `Geppoing`, `Climbing`, `WallJumping`, `Vaulting`, `LedgeHanging`, `Swimming`, `Mounted`, `Sailing`, `ShootingStar`, `Resting`, `Cooking`, `Fishing`, `CarryingObject`, `Stunned`, `Unconscious`.
- **Atribut Karakter:** `ClientState`, `ServerState` (`Idle`, `Attacking`, `CriticalAttacking`, `Skill`, `Blocking`, `Parrying`, `Clashing`, `Stunned`, `PostureBroken`, `KnockedDown`, `Unconscious`, `Dying`, `Executing`, `Carried`, `Carrying`, `Scoping`, `Crouching`, `Dashing`), `Will`/`WillMax`, `Posture`/`PostureMax`, `InternalHealth`/`InternalMaxHealth`, `Dash`/`DashMax`/`DashBonus`, `GeppoMax`, `ReachBonus`, `CombatTagLifetime`.
- **Parameter `CombatSettings`:** `DefenseFactor = 100`, `GearTypedDefenseCap = 0.4`, `PvP.DamageMultiplier = 1.15`, `DashCooldown = 1.2s`, `DashSpeed = 70`, `SoruCooldown = 2.2s`, `SoruSpeed = 90`, `GeppoCooldown = 1.3s`, `GeppoCharges = 2`, `LightFlightSpeed = 80`, `LightFlightDuration = 1.5s`, `LightFlightMax = 3`.
- **Formula `DamageCalculator.CalculateDamage`:**
  - `EffectiveDefense = max(0, Defense * (1 + defBonus) * (1 - defShred) * (1 - defIgnore) - flatPen)` (bila `Defense > 0`)
  - `FinalDamage = BaseDamage * (1 + dmgBonus) * (1 - dmgReduction) * (100 / (100 + EffectiveDefense))`
- **Projectiles (`Modules.Shared.Projectiles` & `Simulation`):** Server menjalankan sweep hitbox (`GetPartBoundsInRadius` / `GetPartBoundsInBox`) dan menandai `HitTypes.Projectile = true` (serta `Gun = true` untuk `"Bullet"`), sementara client memutar visual mirror via `FireAllEffects`.
- **Parry / QTE / Telegraph / Boss Stagger:**
  - `ServerToClient("ParryIndicator", duration, serverTime, label, action)` memunculkan ring parry (`Parry`, `Shatter`, `Counter`, `Discharge`) di `QTEBillboardGui`.
  - `GroundTelegraph` merender bentuk `Circle`, `Box`, `Cone` dengan kategori `Parryable`, `Unparryable`, `Grab`, `Unblockable`, `Guardbreak`.
  - `BossStagger` membaca atribut `BossFatigue`/`BossFatigueMax`, `FatiguedUntil`, `PostureBrokenUntil`, `BreakRecoverUntil`.
- **Target Lock (`Modules.Client.TargetLock`):** Memilih target hidup di `Workspace.Entities` dalam jarak default `150` stud, mengecualikan `Carried`, entity concealed, dan mob quest privat milik player lain (`QuestPrivateOwnerId ~= LocalPlayer.UserId`).

### 3.4 Katalog Style, Fruit, & Skema Entity Mob
- **12 Styles (`StyleData`):** `Auxerre's Blessing`, `Black Leg`, `Boxing`, `Muay Thai`, `One Sword`, `Rokushiki`, `Rush`, `Ryusoken`, `Sniper`, `Spearwing`, `Three Sword`, `Two Sword`.
- **10 Fruits (`FruitData`):** `Barrier`, `Bomb`, `Flame`, `Ice`, `Light`, `Rubber`, `String`, `Surgeon`, `Tremor`, `Wolf`.
- **Atribut Mob (`Workspace.Entities`):** `EntityId`, `MobType`, `MobLevel`, `IngameName`, `Title`, `BanditCrew`, `SpawnZone`, `ServerState`, `Posture`/`PostureMax`, `BossFatigue`/`BossFatigueMax`, `FatiguedUntil`, `PostureBrokenUntil`, `AuthoredMaxHealth`, `PlayerDamageShare`, `DisableAI`, `BossShares`, dan `QuestPrivateOwnerId` (khusus instance mob quest milik satu player).

---

## 4. Sistem Quest, Dialogue, Fast Travel, & Mission

### 4.1 Model Data Quest (`ClientData.ServerData.Quests`)
Disinkronkan lewat `SyncData` dan `QuestEvent`:
- `CompletedQuests`: `{ NonRepeatable = { [questName] = true }, Repeatable = { ... } }`
- `RepeatableCooldowns`: `{ [questName] = unixTimestamp }`
- `[QuestName]`: `{ Tracked, Claimable, ActiveTask, TaskSummary = { Progress, Amount }, Tasks = { [TaskName] = { Name, Type, Order, Complete, Progress, Amount, Description, Journal, QuickAction, Markers = { { MarkerId, Title, TargetInstance, TargetPath, Position, Offset } } } } }`

### 4.2 Daftar Questline (`Modules.Shared.QuestlineData`)

| Order | Questline | Region / Island | Quests | Tales | Boss |
| :---: | --- | --- | :---: | :---: | --- |
| 1 | `Main Questline` | Goa Kingdom | 14 | 9 | — |
| 1.5 | `Heritage` | Shells Town, Arlong Park, Loguetown, Alabasta | 1 | 0 | — |
| 2 | `Shells Town` | Shells Town | 13 | 7 | Axe-Hand Morgan |
| 3 | `Arlong Park` | Arlong Park | 13 | 8 | Saw-Tooth Arlong |
| 4 | `Loguetown` | Loguetown | 12 | 8 | The White Hunter |
| 5 | `Alabasta` | Alabasta | 13 | 6 | The Last Blade |
| 6 | `The First Sea` | Sea | 3 | 0 | — |
| 7 | `Skypiea` | Skypiea | 8 | 6 | — |
| 8 | `Impel Down` | Impel Down | 4 | 0 | — |

### 4.3 Katalog Remote Quest, Dialogue, & Travel

| Remote | Arah | Sub-Action / Payload |
| --- | --- | --- |
| `QuestEvent` | Client → Server | `("RequestAllQuestInfo")`, `("RequestReachLocationSync")`, `("Start", questName)`, `("Claim", questName)`, `("Track", questName, bool)`, `("ReachedLocation", questName, taskName)`, `("MenuHintSeen", id)`, `("MenuHintOutcome", ...)`, `("WalkthroughStep", ...)`, `("ResetWalkthroughs", ...)`, `("SitSupper")` |
| `QuestEvent` | Server → Client | `"All"`, `"Single"`, `"Started"`, `"NewTask"`, `"StepDone"`, `"Completed"`, `"Failed"`, `"TrackOffer"`, `"SetReachLocation"` (`{ QuestName, TaskName, Position, Radius, Active }`) |
| `ProximityAction` | Client → Server | `("RepeatableQuestStart", prompt, questName)`, `("QuestlineReport", prompt, questName)`, `("ReportCompletion", prompt)`, `("QuestGuidanceTrack", prompt)`, `("StyleTrainers", prompt[, "Capstone"])`, `("Substyle", prompt, action)`, `("RaceMaster", prompt, actionOrTable)`, `("PirateInitiate" \| "MarineEnlist" \| "TurnInBountyTags" \| "ClaimRequisition", prompt)`, `("Innkeeper" \| "Apothecary" \| "FruitGivers" \| "Self" \| "MaxProgression" \| "SpearwingTrainerChallenge", prompt, ...)` |
| `QuestFastTravel` | Bi-directional | C→S: `("RequestObjectiveTravel", questName, taskName)`, `("Ready")`<br>S→C: `("Offer", data)`, `("Begin", data)`, `("Done", { Applied = bool })` |
| `FastTravel` | Client → Server | `(destinationButtonName)` dari `PlayerGui.FastTravel.Container` |
| `BoatEvent` | Client → Server | `("FastTravelToTrackedIsland")`, `("Boost", bool)` |
| `TrainerQuestEvent` | Client → Server | `("AttemptBokkenObtain")`, `("Attempt1SSTrainerCheck")`, `("Start1SSTrainerTrial")`, `("Attempt2SSObtain")`, `("Attempt2SSTrainerCheck")`, `("Attempt3SSObtain")`, `("Attempt3SSTrainerCheck")`, `("AttemptBlackLegTrainerCheck")`, `("AttemptBoxingTrainerCheck")`, `("AttemptMuayThaiTrainerCheck")`, `("AttemptSpearwingTrainerCheck")` |
| `LogPoseEvent` | Client → Server | `("SetTracked", entryId)` |
| `QuestSenseEvent` | Client → Server | `("Toggle")` |
| `BountyEvent` | Client → Server | `("OrderBoard")`, `("StartWanted", orderId)`, `("CancelWanted")` |
| `Mission` / `MissionRequest` | Bi-directional | Dispatch & objektif party mission (`MissionHUD` + `MissionObjectives`) |

### 4.4 Mekanisme Pendukung Quest & NPC Dunia
- **Interaksi NPC (`ProximityInteract` + `DialogueHandler`):** NPC berada di `Workspace.Map.Regions.<Region>.ProximityPrompts.QuestNPCs`. `DialogueHandler` me-resolve handler berdasarkan atribut `DialogueHandler`, nama model, atau fallback ke `QuestlineQuestNPC`.
- **Distribusi QuestNPCs per Region:** `Goa Kingdom` (22), `Shells Town` (18), `Arlong Park` (15), `Loguetown` (14), `Skypiea` (14), `Alabasta` (10), `Marine Outpost` (3), `Marrow Island` (2), `Armament Island` (1), `Observation Island` (1), `Thriller Bark` (1), `Goa Forest` (1).
- **Reach-Location (`QuestReachLocationTracker`):** Polling setiap `0.5s` terhadap posisi `HumanoidRootPart`; saat `(HRP.Position - targetPos).Magnitude <= Radius`, client mengirim `QuestEvent("ReachedLocation", questName, taskName)`.
- **Hunt Orders (`Modules.Shared.HuntOrders`):** 4 tier kapal patroli/raider/junk + 6 kapal Named, cooldown `300s`, timeout `900s`, sighting radius `450` stud, hadiah `3,000`–`36,000` Beli.
- **Aturan Claim (`Menu.Quests.ClaimQuest`):** Quest `Story` tanpa `AutomaticQuestlineAdvance = true` membutuhkan laporan ke NPC (`ClaimQuestFromNPC`), sedangkan quest non-story atau auto-advance dapat diklaim langsung dari menu saat `TaskSummary.Progress >= TaskSummary.Amount`.

---

## 5. Snapshot Sesi Live Saat Riset

- **Akun:** `GaringKriuks` (`Raissa D. Figarland`) — `Level: 3 / 120`, `Exp: 84`, `Beli: 2125`, `SP: 12`, `Race: Human`, `Faction: Pirate`, `BodyTrait: Gigantism`, `Subclass: Chef`, `WalkSpeed: 16`, `JumpHeight: 7.2`, `HP: 149.34 / 153`.
- **Quest Aktif:** `Chiyo's Missing Husband` (`Tail the map-maker`, target `Workspace.Entities.GoaThugBoss_0.101`, `QuestPrivateOwnerId: 480088253`, HP `156.58 / 168`) & `Bounty Tier: Wanted Rookie`. Selesai: `A Guiding Hand`.
- **World Snapshot:** `Workspace.Entities` (`26` entity), `Workspace.Markers` (`6` marker: 5 Territory + 1 Quest), `Workspace.WorldFruits` (`0`), `Workspace.HarbourBoards` (`1`: `HuntOrderBoard`), `Workspace.Missions` (`0`).

---

## 6. Arsitektur Modular Beverly Hub (`src/` → `main.lua`)

Mulai **v2.3.0**, source code dipecah ke dalam modul terurut di folder `src/` agar mudah dirawat tanpa mengorbankan kompatibilitas *single-file loader* (`loadstring(game:HttpGet(...))()`):

| Modul | Isi Utama |
| --- | --- |
| `src/01_core_state.lua` | Header epoch, services, global state `S`, `safePcall` diagnostics, palet tema, Smooth Glide Engine, entity/quest helpers. |
| `src/02_faction_combat.lua` | Dual Faction Engine (Pirate & Marine) + Unified Combat, Auto Farm, Boss & InstaKill Engine. |
| `src/03_parry_anim_db.lua` | State Parry Engine, kalibrasi empiris (`parry_cal_v10.json`), dan database statis AnimID (Parts 1–4). |
| `src/04_parry_runtime.lua` | Geometry Engine (`GroundTelegraph`), Dynamic Dash-Intercept, Multi-Attacker Sorting, `SkillEffects` & `Projectiles` hooks, 3D Hitbox Visualizer & Parry HUD. |
| `src/05_lockon_haki.lua` | Lock-On & Target Aim (`F4` / `Y`), Auto Haki/Stats, dan Auto Conqueror Mob Farm v3. |
| `src/06_story_missions.lua` | Auto Main Story v2 (semua arc + 7 minigame), Mission Queue, dan Reach-Location listener. |
| `src/07_world_ship_boss.lua` | Stealth Chest/Fruit Island-Hop, Outpost Capture, Auto Ship Hunt, dan Auto Island Boss. |
| `src/08_player_esp_fish.lua` | Mobility/Survival mods, Proximity Auto-Pause Guard, Drawing ESP, Auto Fishing, Observation Trial & Auto Emission. |
| `src/09_huds_unload.lua` | Server Hop, Discord Webhook, Devil Fruit Notifier, Player Radar UI, Haki Trial HUD, dan `Unload` handler. |
| `src/10_ui_builder.lua` | BeverlyLIB v2.3.0 UI Builder (10 tab fokus, Multi-Select Dropdowns, `AddDependencyBox` progressive disclosure, RichText status). |

### Cara Build `main.lua`
Setiap selesai mengedit file di dalam `src/`, jalankan bundler:
```powershell
powershell -ExecutionPolicy Bypass -File .\build.ps1
```
Script `build.ps1` akan menggabungkan seluruh `src/*.lua`, memverifikasi keseimbangan blok sintaks Luau (`function`/`do`/`if`/`repeat` vs `end`/`until`), dan menghasilkan file tunggal `main.lua` siap eksekusi di root repo.
