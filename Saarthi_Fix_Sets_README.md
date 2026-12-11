# Saarthi: Fix Sets (problems -> files)

How to use: give an AI (a) the problems register (`Saarthi: Problems and Improvements Register`), (b) the problem numbers of one set below, and (c) the files from that set's `$paths` block.
Problem numbers: R1-R15 and S1-S7 are in Part 1 / Part 2 of the register; C-* are in Part 3; Part 4 = plan carry-over; Part 5 = improvements. (There is no R3.) Section 0 = OfflineSetupNotificationReceiver.
Note: code-level claims in the register are unverified; the AI should verify each against the files first.

Base paths used below:
- APP  = C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety
- CORE = C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\packages\saarthi_core

---

## Set 1: Group leave/delete, stale caches, group pages
Problems: R1 (Part 1), C-GRP 1-4 (Part 3), C-DATA 1 and 3 (Part 3), S2 (Part 2, groups left after logout)

```powershell
$paths = @(
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\services\api_service.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\services\database_service.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\groups',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\models\group_model.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\screens\groups',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\screens\main_page_screens\groups_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\screens\main_page_screens\home_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\app\route_loaders.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\app\router.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\app\routes.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\people',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\chat\chat_service.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\chat\data',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\chat\crypto\chat_keys.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\chat\ui\conversations_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\mesh\mesh_keys_sync.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\services\sse_manager.dart'
)
```

## Set 2: Offline chat over BLE (acks, retries, TTL, sync)
Problems: R2 (Part 1), C-CHAT 1-5 (Part 3), C-SEC 5 and 6 (Part 3), R14 (connectivity input), Part 5 "Mesh and chat"

```powershell
$paths = @(
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\chat',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\mesh\mesh_keys_sync.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\core\net\connectivity_service.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\core\net\backoff.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\services\sse_manager.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\guardian\guardian_session.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\ai\assistant\local_llm.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\packages\saarthi_core\lib',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\packages\saarthi_core\pigeon\messages.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\packages\saarthi_core\android\src\main\kotlin\com\example\saarthi_core\chat',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\packages\saarthi_core\android\src\main\kotlin\com\example\saarthi_core\mesh',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\packages\saarthi_core\android\src\main\kotlin\com\example\saarthi_core\guardian\GuardianService.kt',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\packages\saarthi_core\android\src\main\kotlin\com\example\saarthi_core\SaarthiCorePlugin.kt',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\packages\saarthi_core\android\src\main\kotlin\com\example\saarthi_core\CoreStore.kt',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\packages\saarthi_core\android\src\main\kotlin\com\example\saarthi_core\CoreEvents.kt',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\packages\saarthi_core\android\src\main\kotlin\com\example\saarthi_core\Messages.g.kt',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\packages\saarthi_core\android\src\main\AndroidManifest.xml',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\core\notifications',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\services\api_service.dart'
)
```

## Set 3: On-device models, tiers, downloads, Pune guide, model hub UI
Problems: R4 (Part 1), R7 (Part 1), R6 (download completion part), C-AI 4 and 5 (Part 3), Part 5 "Assistant and AI"

```powershell
$paths = @(
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\ai\models',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\ai\engine',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\ai\ui',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\ai\rag',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\ai\offline_setup.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\ai\assistant\local_llm.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\ai\assistant\city_context.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\ai\assistant\assistant_prompt.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\ai\assistant\assistant_router.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\ai\assistant\think_filter.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\settings\storage_settings_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\settings\storage_usage.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\settings\settings_device.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\core\notifications',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\core\push\push_channels.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\core\device',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\app\bootstrap.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\main_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\services\api_service.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\screens\profile\profile_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\pubspec.yaml',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\android\app\src\main\AndroidManifest.xml',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\packages\saarthi_core\android\src\main\kotlin\com\example\saarthi_core\DeviceStats.kt',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\packages\saarthi_core\lib\saarthi_core.dart'
)
```

## Set 4: Notifications and "tell the user when it finishes"
Problems: R6 (Part 1), C-CHAT 4 (Part 3), C-SAFE 9 (Part 3), R2 item 11 (BLE message notification), R4 (download notifications)

```powershell
$paths = @(
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\core\notifications',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\core\push',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\core\deeplinks\deep_link_service.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\services\firebase_service.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\services\sse_manager.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\providers\sse_providers.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\chat\chat_notifier.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\chat\chat_service.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\chat\ui\chat_sections.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\ai\assistant\assistant_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\ai\models\model_download_manager.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\ai\models\download_policy.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\ai\offline_setup.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\ai\rag\city_guides_service.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\main_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\app\app.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\app\bootstrap.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\screens\main_page_screens\enhanced_map_view_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\packages\saarthi_core\android\src\main\kotlin\com\example\saarthi_core\mesh\MeshNotifier.kt',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\packages\saarthi_core\android\src\main\kotlin\com\example\saarthi_core\guardian\GuardianNotification.kt',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\packages\saarthi_core\android\src\main\kotlin\com\example\saarthi_core\CoreEvents.kt',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\android\app\src\main\AndroidManifest.xml'
)
```

## Set 5: Medical records (lazy fetch, caching, offline state, duplicates)
Problems: R5 (Part 1), S5 (medical upload in registration), Part 5 "Safety features" (offline medical ID)

```powershell
$paths = @(
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\services\medical_service.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\screens\medical',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\screens\main_page_screens\home_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\home\medical_card.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\widgets\medical_upload_progress_dialog.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\widgets\enhanced_analysis_dialog.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\widgets\loading_skeleton.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\services\database_service.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\services\api_service.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\emergency.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\screens\auth\registration_final_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\core\net\connectivity_service.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\app\router.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\utils\app_colors.dart'
)
```

## Set 6: Design system, dark mode, contrast, overflow, UI consistency
Problems: R8, R11 (Part 1), C-HOME 1-3, C-HYG (duplicated widgets), Part 4 rows D7 / 7.3 / 7.4, Part 5 "UI and UX"

```powershell
$paths = @(
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\app\theme',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\app\shell',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\app\app.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\main.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\main_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\utils\app_colors.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\utils\theme_manager.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\utils\constants.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\widgets',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\chat\ui',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\home',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\groups\ui',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\settings',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\sos',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\mesh',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\ai\ui',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\screens',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\emergency.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\itenarary.dart'
)
```

## Set 7: Profile / group collapsing headers, person profile, page transitions, navigation patterns
Problems: R12, R13 (Part 1), C-GRP 1, C-HOME 3, Part 5 "UI and UX"

```powershell
$paths = @(
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\screens\profile',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\screens\groups\group_detail_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\groups\ui',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\people',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\chat\ui\chat_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\chat\ui\widgets\group_avatar.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\screens\main_page_screens\home_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\app\router.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\app\routes.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\app\nav',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\app\theme',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\app\shell',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\core\ui',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\main_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\services\profile_photo_service.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\services\api_service.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\utils\app_colors.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\utils\theme_manager.dart'
)
```

## Set 8: Network truth, startup order, permission prompts
Problems: R14, R15 (Part 1), C-NET 1-5 (Part 3), Part 4 rows D1-9 / D1-12, S7 (permissions in manifest)

```powershell
$paths = @(
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\core\net',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\core\permissions',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\core\storage',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\services\network_service.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\services\sse_manager.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\services\firebase_service.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\services\api_service.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\services\tour_service.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\providers\sse_providers.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\main.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\main_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\app\app.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\app\auth_state.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\app\bootstrap.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\app\startup_runner.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\app\router.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\app\shell\saarthi_top_bar.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\onboarding',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\guardian',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\screens\main_page_screens\home_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\screens\main_page_screens\groups_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\screens\main_page_screens\enhanced_map_view_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\ai\offline_setup.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\android\app\src\main\AndroidManifest.xml'
)
```

## Set 9: Location strategy (cell towers, minimal GPS, battery mode, danger-zone fetching)
Problems: R10 (Part 1), C-MAP 1-2 (Part 3), C-SAFE 5 and 7 (Part 3), Part 4 rows D1-8 / 7.5, Part 5 "Location and battery"

```powershell
$paths = @(
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\packages\saarthi_core\android\src\main\kotlin\com\example\saarthi_core\guardian',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\packages\saarthi_core\android\src\main\kotlin\com\example\saarthi_core\CoreStore.kt',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\packages\saarthi_core\android\src\main\kotlin\com\example\saarthi_core\CoreJson.kt',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\packages\saarthi_core\android\src\main\kotlin\com\example\saarthi_core\SaarthiCorePlugin.kt',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\packages\saarthi_core\android\src\main\AndroidManifest.xml',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\packages\saarthi_core\lib\saarthi_core.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\guardian',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\settings\tracking_presets.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\settings\safety_settings_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\home\safety_card.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\home\home_alerts.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\home\home_actions_section.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\ai\assistant\city_context.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\sos\sos_controller.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\screens\main_page_screens\enhanced_map_view_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\screens\main_page_screens\home_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\screens\groups\live_tracking_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\itenarary.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\core\permissions',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\core\places',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\services\database_service.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\services\api_service.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\services\sse_manager.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\pubspec.yaml'
)
```

## Set 10: SOS card Bluetooth control, SOS reliability and mesh status
Problems: R9 (Part 1), C-SAFE 1-10 (Part 3), C-SEC 6 (Part 3), Part 5 "Safety features"

```powershell
$paths = @(
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\sos',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\mesh',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\core\device\bluetooth.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\core\permissions',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\screens\main_page_screens\groups_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\home\home_actions_section.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\home\smart_actions.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\home\quick_actions.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\guardian',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\main_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\app\shell\saarthi_bottom_bar.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\app\router.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\services\api_service.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\packages\saarthi_core\lib',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\packages\saarthi_core\pigeon\messages.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\packages\saarthi_core\android\src\main\kotlin\com\example\saarthi_core\mesh',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\packages\saarthi_core\android\src\main\kotlin\com\example\saarthi_core\guardian\GuardianService.kt',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\packages\saarthi_core\android\src\main\kotlin\com\example\saarthi_core\guardian\GuardianNotification.kt',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\packages\saarthi_core\android\src\main\kotlin\com\example\saarthi_core\guardian\GuardianStartPolicy.kt',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\packages\saarthi_core\android\src\main\kotlin\com\example\saarthi_core\guardian\GuardianWatchdogWorker.kt',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\packages\saarthi_core\android\src\main\kotlin\com\example\saarthi_core\SaarthiCorePlugin.kt',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\packages\saarthi_core\android\src\main\kotlin\com\example\saarthi_core\MeshKeysJson.kt',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\packages\saarthi_core\android\src\main\AndroidManifest.xml'
)
```

## Set 11: Map, itinerary, AI suggestions, live tracking
Problems: S3, S4 (Part 2), C-MAP 1-8 (Part 3), C-DATA 2 (Part 3), C-GRP (live session), R10 (GPS use), Part 4 row 7.5

```powershell
$paths = @(
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\screens\main_page_screens\enhanced_map_view_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\itenarary.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\screens\auth\ai_suggestions_with_dates_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\suggestions\screens\ai_suggestions_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\screens\groups\live_tracking_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\screens\groups\group_detail_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\models\suggestion_model.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\models\group_model.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\core\places\places_client.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\services\api_service.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\services\database_service.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\services\sse_manager.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\services\tour_service.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\providers\sse_providers.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\home\home_alerts.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\home\alert_detail_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\home\alerts_carousel.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\guardian\guardian_session.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\main_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\app\shell\tab_activity.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\app\shell\shell_tabs.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\utils\theme_manager.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\screens\auth\registration_flow_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\android\app\src\main\AndroidManifest.xml',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\.env'
)
```

## Set 12: Assistant behaviour (memory, streaming, routing, privacy of what is sent)
Problems: C-AI 1-6 (Part 3), C-SEC 4 (Part 3), R7 (concurrency, memory, language), Part 5 "Assistant and AI"

```powershell
$paths = @(
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\ai\assistant',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\ai\engine',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\ai\rag',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\ai\models\model_recommender.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\chat\saarthi',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\chat\chat_session.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\chat\mentions.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\widgets\chat\markdown_message.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\core\ui\keyboard_intent.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\core\ui\route_cover.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\chat\ui\chat_sections.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\chat\ui\chat_tab.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\services\api_service.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\services\database_service.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\core\net\connectivity_service.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\main_screen.dart'
)
```

## Set 13: Security, secrets, auth, logout, manifest and platform
Problems: S1, S2, S6, S7 (Part 2), Section 0 (OfflineSetupNotificationReceiver), C-SEC 1-10, C-DATA 7, C-ANDROID 1-5, C-HYG (naming leftovers), Part 4 rows D1-2 / Task 0.2

```powershell
$paths = @(
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\services\api_service.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\services\database_service.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\services\firebase_service.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\services\profile_photo_service.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\services\sse_manager.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\app\auth_state.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\app\bootstrap.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\app\router.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\core\push',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\core\deeplinks',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\screens\auth',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\screens\profile\profile_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\screens\main_page_screens\enhanced_map_view_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\core\places\places_client.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\chat\chat_service.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\chat\crypto',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\guardian\guardian_session.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\ai\assistant\online_assistant.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\ai\engine\edge_ai_runtime.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\utils\constants.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\.env',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\pubspec.yaml',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\README.md',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\android\app\src\main\AndroidManifest.xml',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\android\app\proguard-rules.pro',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\android\app\src\main\kotlin',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\android\app\src\main\java\io\flutter\plugins\GeneratedPluginRegistrant.java',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\android\app\src\profile\AndroidManifest.xml',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\packages\saarthi_core\android\src\main\AndroidManifest.xml',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\packages\saarthi_core\android\src\main\kotlin\com\example\saarthi_core\CoreStore.kt',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\packages\saarthi_core\android\src\main\kotlin\com\example\saarthi_core\MeshKeysJson.kt',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\packages\saarthi_core\android\src\main\kotlin\com\example\saarthi_core\SaarthiCorePlugin.kt',
    'C:\Dev\Smart-Tourist-Safety-App\docs\superpowers\plans\2026-12-02-saarthi-app-overhaul.md'
)
```

## Set 14: Registration, onboarding forms, and validation
Problems: C-REG 1-5 (Part 3), S5 (Part 2), C-SEC 1 and 3 (consent, OTP), R8 (step numbering, "Rakshatra" on Welcome), C-HYG (dead registration files)

```powershell
$paths = @(
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\screens\auth',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\auth\screens',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\screens\registration\registration_step1.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\emergency.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\itenarary.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\suggestions\screens\ai_suggestions_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\models\user_model.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\utils\validators.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\utils\constants.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\widgets\custom_button.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\widgets\custom_text_field.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\widgets\photo_upload_widget.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\widgets\step_indicator.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\widgets\medical_upload_progress_dialog.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\services\api_service.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\services\database_service.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\services\tour_service.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\app\auth_state.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\app\router.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\app\routes.dart'
)
```

## Set 15: Dead code, duplicates, and plan carry-over cleanup
Problems: C-HYG (Part 3), Part 4 (all rows), C-ANDROID 5, Section 0

```powershell
$paths = @(
    'C:\Dev\Smart-Tourist-Safety-App\docs\superpowers\plans\2026-12-02-saarthi-app-overhaul.md',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\pubspec.yaml',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\screens\profile\settings_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\screens\registration\registration_step1.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\suggestions\screens\ai_suggestions_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\features\auth\screens\registration_step2_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\widgets',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\services',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\utils\constants.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\screens\medical\medical_records_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\screens\main_page_screens\home_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\core\ui\keyboard_intent.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\emergency.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\itenarary.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\lib\main_screen.dart',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\android\app\src\main\AndroidManifest.xml',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\android\app\src\main\java\io\flutter\plugins\GeneratedPluginRegistrant.java',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\android\app\src\main\kotlin',
    'C:\Dev\Smart-Tourist-Safety-App\Frontend\tourist_safety\android\app\proguard-rules.pro'
)
```

---

## Quick index: problem -> set

| Problem | Set | Problem | Set |
|---|---|---|---|
| R1 | 1 | C-SEC | 13 (also 2, 10, 12, 14) |
| R2 | 2 | C-DATA | 1, 11, 13 |
| R4 | 3, 4 | C-NET | 8 |
| R5 | 5 | C-SAFE | 9, 10 |
| R6 | 4 (also 3) | C-CHAT | 2, 4 |
| R7 | 3, 12 | C-GRP | 1, 7 |
| R8 | 6, 14 | C-MAP | 9, 11 |
| R9 | 10 | C-HOME | 6, 7 |
| R10 | 9, 11 | C-AI | 3, 12 |
| R11 | 6 | C-REG | 14 |
| R12 | 7 | C-ANDROID | 13, 15 |
| R13 | 7 | C-HYG | 6, 14, 15 |
| R14 | 8 (also 2) | S1, S2, S6, S7 | 13 |
| R15 | 8 | S3, S4 | 11 |
| Section 0 | 13, 15 | S5 | 5, 14 |
| Part 4 | 15 (rows also in 6, 8, 9, 13) | Part 5 | the set of the matching topic |

Not covered by any set (backend or files absent from the dump): Part 6 items. Add the backend repo paths if those are in scope.
