<div align="center">

<a href="https://github.com/Soodoqie/AttuneParser/releases/latest"><img src=".github/assets/banner-live.svg" alt="AttuneParser — Animated Drain Gothic Banner" width="100%" /></a>

<br/>

<p>
  <a href="https://github.com/Soodoqie/AttuneParser/releases/latest"><img src=".github/assets/btn-download.svg" height="42" alt="Скачать ZIP v1.8.0" /></a>
  <a href="#features"><img src=".github/assets/btn-features.svg" height="42" alt="Возможности" /></a>
  <a href="#tabs"><img src=".github/assets/btn-tabs.svg" height="42" alt="Вкладки /ap" /></a>
  <a href="CHANGELOG.md"><img src=".github/assets/btn-changelog.svg" height="42" alt="Changelog" /></a>
  <a href="https://t.me/sodooqie"><img src=".github/assets/btn-tg.svg" height="42" alt="Telegram @sodooqie" /></a>
</p>

<p>
  <a href="https://github.com/Soodoqie/AttuneParser/releases/latest"><img src="https://img.shields.io/github/v/release/Soodoqie/AttuneParser?style=flat-square&color=d4d4d8&labelColor=09090b&label=release" alt="Release" /></a>
  <a href="https://github.com/Soodoqie/AttuneParser/releases/latest"><img src="https://img.shields.io/github/downloads/Soodoqie/AttuneParser/total?style=flat-square&color=27272a&labelColor=09090b&label=downloads" alt="Downloads" /></a>
  <a href="https://github.com/Soodoqie/AttuneParser/actions"><img src="https://img.shields.io/github/actions/workflow/status/Soodoqie/AttuneParser/release.yml?style=flat-square&color=27272a&labelColor=09090b&label=lupa+ci" alt="CI" /></a>
  <img src="https://img.shields.io/badge/wow-3.3.5a%20prime-27272a?style=flat-square&labelColor=09090b" alt="WoW 3.3.5a Prime" />
</p>

<img src=".github/assets/terminal-live.svg" alt="AttuneParser live runtime terminal" width="100%" />

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/assets/divider-live-dark.svg" />
  <img src=".github/assets/divider-live-light.svg" alt="" width="520" />
</picture>

</div>

**AttuneParser** — серверно-синхронизированное ядро для системы **Поглощения предметов и ковки** на **WoW 3.3.5a (WoW Prime)**. Оформлен в стиле интерфейса **WoW Prime**, защищён от combat taint и ошибок `#134`, мгновенно переживает `/reload` без шторма запросов и служит общим источником данных для [**TalorianTP**](https://github.com/Soodoqie/TalorianTP).

<a id="features"></a>

### `// 01. FEATURES`

<table>
<tr>
<td width="50%" valign="top">

#### `†` Топ инстов и база `20 937` вещей
- **Умный рейтинг рейдов и данжей** в режимах *Новые*, *Ковка → 90%*, *Дар среды* и *С 1-го уровня*.
- **Свежая оффлайн-база клиента:** `20 937` предметов, `20 827` русских названий, `10 717` верифицированных профилей статов и `3 500` классовых масок.
- **Точные фильтры:** класс/аккаунт, эра, сложность, без КД, без долгих квестов, **«Без зелени»** (скрывает треш-зелень в рейдах) и живой поиск.

</td>
<td width="50%" valign="top">

#### `†` Вехи `ATREW_1129` и награды
- **Отдельное окно «Вехи и награды разделов»** с фильтрами и получением наград в 1 клик (`ACMSG_ATZ_CLAIM`).
- **Недельный лимит Эмблем льда**, трекинг титанических вех и сундуков разделов.
- **Живые индикаторы** готовых наград в шапке `/ap`, Сводке, окне инстов и на медальоне у миникарты.

</td>
</tr>
<tr>
<td width="50%" valign="top">

#### `†` Автоковка Вальдриса и Банк вещей
- **Панель прямо в окне Вальдриса:** очередь подходящих вещей из сумок, Банка вещей и экипировки с выбором порядка (*сначала худшие*, `ilvl`, качество, статы).
- **Безопасный возврат снятой экипировки** (включая BoE с автоподтверждением `EQUIP_BIND`) без зависаний, пауз и фризов FPS.
- **Умный автосклад в Банк вещей:** не трогает дубли и поглощённые / готовые к ковке предметы.

</td>
<td width="50%" valign="top">

#### `†` Калькулятор статов, Аукцион и Мор'Кел
- **Калькулятор `/ap stats`:** раскладка бонусов Поглощения, Paragon, `Custom_SlotEnchant` и остаточных множителей.
- **Аукцион (`PrimeAH` и классический 3.3.5):** боковая панель выгодных лотов, автовыкуп с проверкой списания золота, фильтры дублей и рецептов.
- **Путеводитель, Обмен и Мор'Кел:** бейджи лута боссов, оценка Trade в чате, распыление и плитка в **PrimeHub (`/hub`)**.

</td>
</tr>
</table>

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/assets/divider-live-dark.svg" />
  <img src=".github/assets/divider-live-light.svg" alt="" width="460" />
</picture>
</div>

<a id="tabs"></a>

### `// 02. INTERFACE TABS`

| Вкладка `/ap` | Назначение |
| --- | --- |
| **Топ инстов** | Рейтинг рейдов и подземелий по профиту новых вещей, доковки до 90%, Дара среды и 1-го уровня. По ПКМ выставляет цель в **TalorianTP**. |
| **Обзор и Дары** | Прогресс аккаунта, кнопка **Вех и наград разделов**, памятка *«Как идёт опыт?»*, запасы пыли, Paragon и сводка статов. |
| **Сумки и Ковка** | Все непоглощённые и недокованные вещи из сумок, банка, Банка вещей, Сборщика и гильдбанка + чёрный список (`ЧС`). |
| **Сеты T9 / T10** | Сводная матрица классовых комплектов T9 и T10 с быстрой проверкой недостающих частей. |
| **События и Боссы** | Автопоглощение, автопродажа, автонадевание/автосклад в Банк вещей, Мор'Кел, сундук M+ и таймеры мировых боссов. |
| **Калькулятор (`/ap stats`)** | Детальный расчёт характеристик персонажа с учётом корзин Поглощения, Paragon и сокетов. |
| **Настройки** | Мастер блоков (`/ap blocks`), пресеты (*Всё включено*, *Только Топ*, *Фарм и Ковка*), фильтр «Без зелени», интервал ковки и связка с **TalorianTP**. |

<div align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/assets/divider-live-dark.svg" />
  <img src=".github/assets/divider-live-light.svg" alt="" width="460" />
</picture>
</div>

<a id="install"></a>

### `// 03. INSTALL & COMMANDS`

1. Полностью закройте WoW. Скачайте свежий **`AttuneParser-v*.zip`** со страницы [**Releases**](https://github.com/Soodoqie/AttuneParser/releases/latest).
2. Распакуйте папку `AttuneParser` в `Interface\AddOns\`.
3. Если пользуетесь Талорианом, обновите [**TalorianTP до версии 4.7.0**](https://github.com/Soodoqie/TalorianTP/releases/latest) после установки ATP.
4. Запустите WoW заново. Введите `/ap ver` и проверьте номер версии и отметку `RSA OK`.

<details>
<summary><strong><code>›</code> Список слэш-команд (/ap)</strong></summary>

<br/>

| Команда | Действие |
| --- | --- |
| `/ap` | Открыть / закрыть главное окно |
| `/ap blocks` | Мастер настройки видимых блоков |
| `/ap top` / `/ap bags` / `/ap sets` / `/ap srv` | Открыть нужную вкладку напрямую |
| `/ap stats` | Открыть калькулятор характеристик |
| `/ap forge` / `/ap forge sort worst` | Статус ковки Вальдриса и сортировка очереди |
| `/ap minimap` | Показать / скрыть иконку у миникарты |
| `/ap cfg` | Открыть вкладку настроек |

</details>

<details>
<summary><strong><code>›</code> Архитектура быстрого /reload и Zero-Taint</strong></summary>

<br/>

- Пассивная логин-синхронизация + гидратация Атласа из `AttuneAtlasDB` — **0 лишних серверных шепотов** при `/reload`.
- Убран автопрогрев зон на входе, полная координация с `PrimeCacheWarmer.Busy()` — **0 волн `GetItemInfo` / `SetHyperlink`**.
- Компактный 1-строчный формат `AttuneParserDB.itemStats` (`CompactItemStatsDB`) — в ~20 раз меньше вес `SavedVariables`.
- Каждый тег проходит `test_static.py` (`OP_SETGLOBAL`, `< 195` локалов) и 35 прогонов `test_hardmode_tracks.py` в Lupa.

</details>

<div align="center">

<br/>

<picture>
  <source media="(prefers-color-scheme: dark)" srcset=".github/assets/divider-live-dark.svg" />
  <img src=".github/assets/divider-live-light.svg" alt="" width="380" />
</picture>

<br/>

<sub>† <a href="https://github.com/Soodoqie/AttuneParser/releases/latest"><strong>Latest ZIP</strong></a> · <a href="CHANGELOG.md">Changelog</a> · <a href="https://t.me/sodooqie">t.me/sodooqie</a> · <a href="https://github.com/Soodoqie"><code>./soodoesqai.sh</code></a> †</sub>

</div>
