# Статистика Kinledger (Google Analytics for Firebase)

Выходит в 1.0.1, схема как в Hearthmend и Sortelier. Обертка: `Kinledger/App/UsageAnalytics.swift`.
Продукт `FirebaseAnalyticsCore` (без IDFA/AdSupport), IDFV, рекламные сигналы и подмена делегата выключены
в `project.yml`. Firebase сам ничего не собирает (`FIREBASE_ANALYTICS_COLLECTION_ENABLED = false`),
сбор включает `UsageAnalytics.start()`, если человек не выключил его в Me.

## Что не уходит никогда

Тексты записей, заметки, суммы, категории (врач, аптека и т. п. говорят о здоровье), чеки, имена, контакты семьи,
id аккаунта Sign in with Apple. `setUserID` не вызывается: статистика не связана с облачным аккаунтом.
Уходят только счетчики, флаги и названия экранов. Проверяет `KinledgerTests/UsageAnalyticsTests.swift`.

## Что уходит

| Событие | Когда |
|---|---|
| `app_installed` (`is_update`) | первый запуск версии со статистикой; `is_update = 1` у тех, кто обновился с 1.0 и уже вел записи |
| `onboarding_step` (`step`: 1, 2) | показан шаг онбординга |
| `onboarding_complete` (`recipients`) | онбординг пройден; сколько людей добавлено для отчета |
| `onboarding_restore_opened` | на первом экране нажали Restore |
| `entry_saved` (`kind`: time / money / time_money / visit, `is_new`, `has_receipt`, `has_note`, `entries_total`) | сохранена запись |
| `report_shared` (`via`: pdf / link, `include_notes`, `entries`) | отчет отправлен |
| `report_link_failed` | ссылку на отчет сделать не удалось |
| `paywall_shown` (`source`: me / tax_export / report_pdf / report_link, `trial_offered`) | открыт экран Pro; `trial_offered`: App Store дает этому Apple ID бесплатную неделю |
| `paywall_plan_selected` (`purchase_product_id`) | выбран другой план |
| `paywall_closed` (`source`, `purchased`, `seconds`) | экран Pro закрыт: с покупкой или без, сколько секунд был открыт |
| `trial_started` (`purchase_product_id`) | начата бесплатная неделя (это не доход: `purchase` не шлется) |
| `purchase_started` / `purchase_cancelled` / `purchase_pending` / `purchase_failed` (`purchase_product_id`) | покупка Pro |
| `purchase` (`value`, `currency`, `item_id`) | платная покупка без пробного периода: стандартное событие GA4, доход в отчетах |
| `restore_purchases` (`result`: found / not_found / failed) | восстановление покупок |
| `tax_export`, `data_export`, `diagnostics_sent` | экспорт для налогов, экспорт всех данных, отправка диагностики |
| `reminder_on` / `reminder_off`, `reminder_opened` | напоминание 1-го числа; открыли приложение по нему |
| `entry_trashed` (`entries_total`) | запись в корзине |
| `report_month_changed` (`months_back`) | на вкладке отчета выбран другой месяц |
| `review_prompted` (`entries_total`) | iOS попросили показать оценку (после 5-й и 25-й записи) |
| `backup_on` / `backup_off`, `report_links_off`, `cloud_account_deleted` | облачная копия |
| `screen_view` (`screen_name`: today, log, report, me, quick_log, paywall, tax_export, onboarding) | показ экрана |
| `daily_state` | раз в день: `entries_total`, `entries_30d`, `time_entries`, `money_entries`, `receipts`, `recipients`, `is_pro`, `backup_on`, `reminder_on`, `country` (US/UK/CA/AU/EU/OTHER), `days_since_first_seen` |
| user properties `build_type`, `first_seen_week`, `is_pro`, `backup_on` | для разрезов и когорт |

У всех событий есть параметр `screen` (экран, на котором случилось).

## Когда ничего не отправляется

Установка не из App Store: TestFlight и сборки из Xcode не шлют ничего (проверяет `AppTransaction` из StoreKit;
если он не ответил, тоже ничего). Нет `GoogleService-Info.plist` (локальная сборка, сборка без секрета), Debug, симулятор, снимки экрана (`-screenshots`),
человек выключил «Share anonymous usage statistics» в Me. Выключатель виден только в установке из App Store.
Локальная проверка: plist в `tools/analytics/`, `tools/analytics/add_firebase_config.sh app.kinledger`,
`xcodegen generate`, запуск на устройстве с `-AnalyticsDebug -FIRDebugEnabled`, события видны в Firebase → DebugView.

## Включение (владелец), вместе с 1.0.1

Сделано: приложение в Firebase (проект zenhab-59f87), `MARKETING_VERSION` 1.0.1, политика и `appstore/app-privacy.md` обновлены. Осталось: секрет (п. 2), шаги 3–5.

1. Firebase console → проект с остальными приложениями → «Добавить приложение» → iOS,
   bundle ID `app.kinledger`, имя Kinledger. Скачать `GoogleService-Info.plist`.
2. Секрет GitHub: `gh secret set GOOGLE_SERVICE_INFO_PLIST < ~/Downloads/GoogleService-Info.plist`.
   Без секрета или с plist на другой bundle ID сборка TestFlight не падает: warning в логе, статистика выключена.
   Сборки 1.0.0 конфиг не получают никогда (проверка версии в `testflight.yml`): в ответах App Privacy для 1.0
   статистики нет. Поэтому секрет можно задать заранее, статистика появится с первой сборки 1.0.1.
3. GA4 → Администратор → «Специальные определения»: user properties `build_type`, `is_pro`, `backup_on`,
   параметры событий `kind`, `via`, `source`, `step`, `result`, `purchase_product_id`, `trial_offered`, `purchased`. `build_type` почти всегда `appstore`; другие значения дают только запуски с `-AnalyticsDebug`.
4. App Store Connect → App Privacy (с 1.0.1), в дополнение к тому, что в `appstore/app-privacy.md`:
   Identifiers → Device ID; Location → Coarse Location; Purchases → Purchase History; Usage Data → Product Interaction.
   Для всех четырех: **не связано с личностью, не для отслеживания, цель Analytics**. В `Kinledger/PrivacyInfo.xcprivacy` уже указано.
5. Политика `docs/privacy.md` (публикуется на сайте): (сделано в 1.0.1) заменить пункт
   «No advertising, analytics, or tracking SDKs…» текстом ниже и добавить раздел.

### Текст для политики

> - No advertising or tracking SDKs, and no tracking across apps or websites.
>
> ## Anonymous usage statistics
>
> From version 1.0.1, Kinledger uses Google Analytics for Firebase to count how the app is used: for example how many
> entries are logged, which screens are opened, whether a report was shared, and which plan was bought. It never
> receives what you write, amounts, categories, receipts, names, contacts or your account. Google sees an
> app-generated identifier and an approximate location from the network, not linked to you. There is no advertising
> identifier (IDFA). You can turn this off any time in Me → Share anonymous usage statistics.

## Воронки

- Первая сессия: `first_open` → `onboarding_step` (1) → (2) → `onboarding_complete` → `entry_saved` → `report_shared`.
- Деньги: `paywall_shown` по `source` и `trial_offered` → `paywall_plan_selected` → `purchase_started` → `trial_started` / `purchase` (или `paywall_closed` с `purchased = 0`).
- Удержание: «Когорты» по `first_seen_week`; живость лога: `daily_state.entries_30d`.
