# Имена Daedalion 2.0a

**Статус — принято maintainer 2026-12-03** (все вопросы §3 решены по рекомендациям; autoload — один загрузчик `Framework`). Обязательные решения — переезд в `addons/daedalion/`, отсутствие совместимых имён 1.x, `class_name` у каждого скрипта-типа, простые публичные и предметно квалифицированные внутренние имена. Выбор конкретных имён, маршрутов для смешанных файлов и нейтрального пространства настроек ниже — предложение для утверждения. Основание — [решения maintainer](modularity-plan.md:7), [архитектура модулей](modularity-plan.md:192), [GameProfile](modularity-plan.md:264), [этапы](modularity-plan.md:318).

**Результат проверки снимка.** В `addons/cogito/` **375** файлов `.gd`. У **183** есть `class_name`, у **192** его нет. **95** имён начинаются с `Cogito`. Числа 179/196/92 получаются, если искать только строки, начинающиеся с `class_name`. Такой поиск теряет четыре объявления с `@abstract`, три из них брендированные. Карта ниже покрывает 375 путей, предлагает 366 основных типов и снятие девяти прежних реализаций. Для 366 имён получены **ноль дубликатов, ноль совпадений с ClassDB установленного Godot 4.7.2 и ноль совпадений с именованными скриптами остальных аддонов и тестов снимка**. [CogitoPlayer](../../addons/cogito/CogitoObjects/cogito_player.gd:6), [DetectionIndicator](../../addons/cogito/CogitoNPC/detection/detection_indicator.gd:2), [CogitoPlayerState](../../addons/cogito/SceneManagement/cogito_player_state.gd:1), [CogitoHud](../../addons/cogito/Scripts/cogito_hud.gd:1).

Версия аддона на диске — 1.4.0, версия протокола — 28. Версия движка в CI — 4.7.2. Исследование выполнено без Git, сетевых команд и изменения файлов. Сканер и отдельная проверка ClassDB работали в памяти. Игровые сцены, экспорт и миграция не запускались. [Readme.md:9](../../Readme.md:9), [docs/README.md:5](../../docs/README.md:5), [plugin.cfg:6](../../addons/cogito/plugin.cfg:6), [net_config.gd:5](../../addons/cogito/Networking/net_config.gd:5), [checks.yml:9](../../.github/workflows/checks.yml:9).

## 1. Правила

| Область | Норма и пример | Зачем |
|---|---|---|
| Каталоги | `core/<обязанность>/`, `modules/<domain>/<module>/`, `editor/<область>/`, `demo/<содержание>/`. Сегменты — английский ASCII `snake_case`. Например, `modules/movement/ledge_climb/`. | Путь показывает владельца и одинаково работает на файловых системах с разным учётом регистра. |
| Файлы типов | Один самостоятельный тип — один `.gd` с `class_name`. Основа имени — `class_name.to_snake_case()`. Например, `GridInventoryView` → `grid_inventory_view.gd`. Вложенный самостоятельный тип при переносе получает свой файл. | LSP, ревью и поиск дают один ответ на вопрос «где объявлен тип». |
| Сцены | Собственная сцена корневого типа и его скрипт имеют одну основу — `door.tscn` и `door.gd`. Авторский вариант с общим скриптом получает собственное содержательное имя — `sliding_lab_door.tscn`. | Сохраняет пару сцена–скрипт и позволяет иметь несколько экземплярных конфигураций одного типа. |
| Ресурсы и ассеты | Типизированное содержимое именуется по экземпляру — `steel_door.tres`, `survival_horror.tres`. Данные, формы, звук и представление хранятся у владельца. Производные `.uid` и `.import` следуют за исходником средствами Godot. | Профиль может исключить ресурсы отключённого модуля. |
| Публичность | Публичный тип — контракт между владельцами или тип, который автор размещает, наследует, экспортирует либо выбирает в Inspector. Примеры — `Door`, `ItemStack`. Внутреннему типу дают предметный квалификатор — `GridCursorController`, `ZombieGrabBehavior`. Оба имеют `class_name`. | Удобство автора сочетается с одной глобальной таблицей GDScript. |
| Орфография | US English — `Behavior`, `Color`, `Center`. Сокращения в новых типах как слова — `Ui`, `Hud`, `Npc`, `Id`, `Rpc`; в полях — `hud_view`, `npc_id`. Написание внешних API сохраняется, например `ENetMultiplayerPeer`, `Node3D`. | Из одного имени однозначно получается имя файла. В исходниках уже сосуществуют `CogitoNPC`, `CogitoNpcTargetPolicy`, `CogitoAttributeUi`. |
| Число | Тип и один экземпляр — единственное число, коллекция — множественное, именованное множество — `Set`, индекс — `Index`. Например, `ItemStack`, `stacks`, `QuickslotSet`. | Отличает элемент, агрегат и поиск по ключу. |
| `Module`, `Ability`, `Behavior` | `Module` — описание или точка регистрации подключаемого пакета, например `LedgeClimbModule`. `Ability` — игровая способность актёра с условиями и фазами, `LedgeClimbAbility`. `Behavior` — подключаемый алгоритм поведения агента, `NpcPatrolBehavior`. | Манифест, механика персонажа и выбор действий AI имеют разный жизненный цикл. |
| `Component`, `Controller` | `Component` — прикрепляемый к сцене узел с одной обязанностью, например `CarryableComponent`. `Controller` — объект, который координирует переходы и исполнителей одной функции, например `EquipmentController`. | Имя подсказывает, что автор добавляет в сцену и кто управляет операцией. |
| `Service`, `Manager`, `System` | `Service` разрешён для предоставляемого через типизированный контракт сервиса с областью `session/world/entity/local_view`. Пример — `HitHistoryService`. Новые общие суффиксы `Manager` и `System` запрещены. | У сервиса видны потребители, поставщик и срок жизни. |
| `State`, `Settings`, `Definition` | `State` — изменяемое состояние конкретного экземпляра, `MotorState`. **`Settings`** — единственный технический суффикс редактируемых параметров, `MotorSettings`. Самостоятельный авторский объект получает предметное существительное — `Quest`, `LootTable`; `ItemDefinition` и `WorldDefinition` обозначают определения контента с собственной идентичностью. Запрещены синонимы `Data`, `Def`, `Config` для мешка параметров. | Настройки профиля, определение контента и состояние актёра нельзя случайно разделить между экземплярами как один изменяемый Resource. |
| `View`, `Widget`, `Panel` | `View` — проекция модели, `GridInventoryView`. `Widget` — повторно используемый элемент, `QuickslotCellWidget`. `Panel` — составная поверхность взаимодействия с фокусом или навигацией, `InventoryPanel`. | Имя отражает ответственность UI независимо от нативного класса `Control`. |
| `Rule`, `Policy` | `Rule` — одна чистая операция над переданными значениями, например `StairStepRule`. Множественный суффикс `Rules` не используем. `Policy` — заменяемое решение, которому можно передать контекст или результаты запроса, например `RespawnPlacementPolicy`. | Чистую логику можно выполнять при replay; запрос геометрии и запись состояния имеют отдельных владельцев. |
| `Record`, `Snapshot`, `Event` | `Record` — версионируемая долговечная запись, `PlayerIdentityRecord`. `Snapshot` — состояние на конкретный tick/revision, `OwnerCheckpointSnapshot`. `Event` — тип данных об одном произошедшем событии, например `NoiseEmittedEvent`. `Codec` кодирует и декодирует значение. | Сохранение, восстановление предсказания и разовый эффект имеют разные гарантии повторного применения. |
| Сеть и общие слова | Префикс `Net` по умолчанию не используется. `Endpoint` — адресуемая граница доставки, `Transport` — транспорт, `Adapter` — преобразователь между двумя контрактами. Примеры — `StockEndpoint`, `MotorAuthorityAdapter`. Голые `Helper`, `Util`, `Tools`, `Globals`, `Base`, `Advanced`, а также хвост `PD` запрещены. | По имени можно найти функцию без знания её происхождения из папки `Networking` или старой версии. |
| ID модулей | Два сегмента `<domain>.<module>`, каждый соответствует `[a-z][a-z0-9]*(?:_[a-z0-9]+)*`. Примеры — `movement.ledge_climb`, `inventory.grid`. Разрешённые домены этой карты — `audio`, `combat`, `craft`, `economy`, `element`, `input`, `interaction`, `inventory`, `movement`, `network`, `npc`, `physics`, `quest`, `save`, `survival`, `transport`, `ui`, `view`. Новый домен добавляется в реестр при ревью. | ID стабилен при переименовании класса или переносе файла. `core`, `editor`, `demo` обозначают размещение, а не игровые модули. |
| Capability и сервис | ID контракта — `<domain>.<feature>.<contract>`, например `movement.motor.clearance`, `inventory.stock.holdings`. `scope`, версия контракта и ID реализации — отдельные поля. Несколько реализаций могут предоставить один ID; выбранный профиль разрешает единственного поставщика обязательного одиночного сервиса. | Потребитель зависит от контракта и области, а не от класса реализации. |
| Настройки | В `settings_patch` ключ локален модулю — `probe_length_m`, `max_speed_mps`. Полная ссылка для диагностики — `movement.ledge_climb / probe_length_m`. В ProjectSettings хранить вход в профиль — **`framework/default_profile`**. | Настройки отключённого модуля не засоряют глобальный проект. Размерность исключает скрытые преобразования. |
| Autoload | **Один собственный autoload — `Framework`** (тонкий загрузчик, решение maintainer 2026-12-03). Он не хранит игрового состояния: читает `framework/default_profile`, создаёт контекст сессии и контексты миров, даёт доступ `Framework.world_of(node)` / `Framework.session()`; сервисы модулей создаются в контексте мира только для включённых модулей. Остальные восемь autoload 1.x снимаются (владельцы — таблица 2.3). Сторонний `InputHelper` сохраняет имя в клиентской конфигурации. | F6 и `@tool`-скрипты работают без обвязки в каждой сцене; изоляция миров как без autoload; dedicated не создаёт клиентских сервисов. |
| Действия | `InputMap` — `<контекст или функция>_<действие>`, например `movement_jump`, `quickslot_select_1`. Системные `ui_accept`, `ui_cancel` и другие действия Godot сохраняют имя. Собственные действия не занимают `ui_*`. Манифест отдельно задаёт контекст, тип `axis/held/edge` и привязки. | Одинаковая кнопка может работать в меню и мире; строка не становится неявным номером байта. |
| Группы узлов | Только явный тег членства, `<domain>_<роль>` в единственном числе — `interaction_target`, `movement_water_zone`. Отбор ограничивает `WorldContext`. Участие в save, получение сервиса и адресация игрока регистрируются явно. | У групп нет схемы, типа или изоляции мира. |
| Сигналы | Уведомления о факте — `health_changed`, `hold_started`, `hold_finished`, `noise_emitted`. `*_changed` несёт новое значение или ревизию. `*_requested` допустим для уведомления, что запрос поступил. Команда с обязательным получателем или результатом — метод `try_*`. | Подписчик различает намерение, подтверждение и прогресс; повтор baseline не воспроизводит действие. |
| Методы и поля | Метод — глагол. `get_` читает значение, `is_` проверяет состояние, `has_` — наличие, `can_` проверяет возможность без побочного эффекта, `try_` выполняет попытку с явным результатом. Например, `can_transfer` и `try_transfer`. Внутренние поля и методы — с `_`. | По месту вызова видно, может ли измениться мир. |
| Обработчики и хуки | `_on_<источник>_<сигнал>` — только подключённый обработчик, например `_on_stock_committed`. Переопределяемый хук — глагол договора, например `_capture_state`, `_restore_silent`; штатные `_ready`, `_physics_process` сохраняются. | Соединения сцен можно отличить от точек расширения и проверить отдельно. |
| Константы, enum, экспорт | Константа и значение enum — `UPPER_SNAKE_CASE`; имя enum — `PascalCase`, единственное число, например `enum SimulationKind { INPUT, CONTACT }`. Экспорт — публичное `snake_case`, булев флаг — `is_`/`has_` либо положительное прилагательное `enabled`. `@export_group("Ledge probe")` — краткая предметная группа в sentence case. | Inspector читается как форма, сериализованные свойства остаются предсказуемыми. |
| Сохранение | `schema_id` или `component_key` — стабильный смысловой ID, например `inventory.stock.contents`; `schema_version` — отдельное целое. Поля — `snake_case`, например `stack_id`, `remaining_ticks`. Адрес — `(world_id, birth_entity_id, component_key)`. | Переименование узла, класса или сцены не меняет идентичность. |
| Сеть | Сообщение — `<domain>.<module>.<message>`, например `inventory.stock.transaction_request`. Числовые `wire_id` назначаются в версионируемой таблице схемы, `0` резервируется как недействительный. Хранить явно направление, канал, надёжность, версию и форму payload. Отдельно проверять стабильность компактных номеров внутри версии. | Перестановка модулей или enum не меняет значение пакета. |
| Операторский интерфейс | Префикс переменной — `GAME_`, собственного флага — `--game-`, лог — `[<module_id>] <event> key=value`. Например, `GAME_CARRY_TRACE`, `--game-port`, `[network.session] ready port=7777`. Утверждённая семантика §D для `--world`, `--world-definition`, `--entry` сохраняется; `--game-profile` уже соответствует правилу. Флаги движка остаются до разделителя `--`. | Один поиск находит контракт, а операторские скрипты не зависят от бренда и локализации. |
| `user://` | `settings/` — пользовательские предпочтения, `identity/` — закрытые клиентские реквизиты, `worlds/<run>/` — прохождения, `logs/` — диагностика. Имена членов поколения — `manifest.json`, `owners/<token>.json`, `players/<digest>.json`. | Название прохождения, профиль игры и удостоверение игрока имеют разные области жизни. |
| Перевод | Ключ — `<domain>.<feature>.<meaning>`, например `interaction.door.open`, `ui.menu.resume`. Видимый текст, проценты, placeholders и переводы хранятся в каталоге. Реальное имя элемента не образуется переводом. | Смена копирайта и языка не меняет API. |
| Тесты | В корневом `tests/` зеркалировать владельца — `tests/modules/inventory/grid/grid_transaction_test.gd`, `tests/core/profile/profile_compiler_test.gd`. Тип — `GridTransactionTest`, метод — `test_<условие>_<результат>`, например `test_full_grid_rejects_transfer`. Fixtures рядом в `fixtures/`. | Существующий gdUnit runner находит тесты; вместе с владельцем переносится проверяемый инвариант. |
| Демо | Отдельные точки старта `demo/entries/lobby.tscn`, `demo/entries/laboratory.tscn`. Префикс `Demo` полезен для глобального типа примера, например `DemoLaserRifle`. Для ассетов достаточно расположения в `demo/`. | Игре не нужно переименовывать демо-объекты или экспортировать их вместе с игровым модулем. |

**Выбор корня ProjectSettings.** `framework/default_profile` наиболее однозначен в Inspector и оставляет коротким действительный ключ. `game/default_profile` короче, но занимает самое вероятное пространство самой игры. `fw/default_profile` ещё короче, но плохо находится по поиску. Рекомендация — `framework`. Имя `daedalion/default_profile` в §D — пример до применения обязательного §0. Существующий ключ записан в проекте и повторён строковой константой в двух скриптах. [modularity-plan.md:17](modularity-plan.md:17), [modularity-plan.md:288](modularity-plan.md:288), [project.godot:37](../../project.godot:37), [cogito_globals.gd:5](../../addons/cogito/cogito_globals.gd:5), [cogito_plugin.gd:5](../../addons/cogito/cogito_plugin.gd:5).

**Проверка в CI.** Предлагается `tools/names.py`, вызываемый из `tools/check.sh lint`. Существующие `gdlint` и `gdformat` уже отвечают за синтаксис и формат. Перечисление собственных исходников можно переиспользовать из `tools/project_scripts.py`. Для поиска конфликтов читать также **имена** сторонних типов, не применяя к чужому коду правила переименования. [tools/lint.py:30](../../tools/lint.py:30), [tools/lint.py:66](../../tools/lint.py:66), [tools/project_scripts.py:7](../../tools/project_scripts.py:7), [Readme.md:27](../../Readme.md:27).

- **Статически проверять** наличие `class_name` с учётом аннотаций, один тип на файл, соответствие основы, ASCII и регистр путей, столкновения после `casefold`, запрещённые бренды и общие суффиксы. Из проверки бренда исключить ровно путь установки `addons/daedalion/`, атрибуцию, лицензии и исторические материалы. Проверять также `project.godot`, настройки плагина, сцены, `.tres`, gettext, метаданные, строки `res://`, аргументы процессов и документацию действующих контрактов.
- **В headless Godot нужной версии** брать `ClassDB.get_class_list()`, имена singleton, встроенные типы GDScript и `ProjectSettings.get_global_class_list()`. Сверять с autoload и полным набором **устанавливаемых** модулей, включая взаимно исключённые профилем. Проверять headless-импорт и загрузку каждой сцены: одно сравнение строк не выявляет сломанный `NodePath`, `ExtResource`, `.uid` или animation method track.
- **По manifest/профилю** проверять синтаксис и уникальность ID, зарегистрированные домены и области, известные settings, единственного поставщика, имена действий и групп, уникальность wire ID в своей таблице, направление сообщений, согласованность save schema и одинаковый digest при перестановке записей. Расхождение с опубликованной схемой требует изменения её версии. [modularity-plan.md:210](modularity-plan.md:210), [modularity-plan.md:288](modularity-plan.md:288).
- **На ревью** решать, является ли тип публичным, чист ли `Rule`, действительно ли событие уже произошло, удачно ли предметное слово, где заканчивается UI и начинается состояние игры, можно ли объединить два похожих понятия. По одному суффиксу это не установить.
- **Во время 2.0a** вести `tools/names_map.json` с полями `old_path`, `old_symbol`, `kind`, `decision`, `new_path`, `new_symbol`, `visibility`, `module_id`, `stage`, `status`, `reason`, `replaced_by[]`. Исходная строка для трассировки пересчитывается. В каждом этапе сверять новые файлы, удалённые входы и заменяющие тесты. CI генерирует этот документ и список занятых глобальных имён; расхождение с JSON роняет сборку. До M16 разрешать только перечисленные ещё не перенесённые исходники 1.x. На M17 проверять чистую установку, клиентский и dedicated-экспорты. [modularity-plan.md:22](modularity-plan.md:22), [modularity-plan.md:324](modularity-plan.md:324), [modularity-plan.md:344](modularity-plan.md:344).

У `core/framework.gd` глобальное имя `Framework` регистрирует autoload. Godot отклоняет одноимённый `class_name`. Проверка делает исключение только для этого файла при зарегистрированном singleton.

## 2. Карта снимка → 2.0a

### 2.1. Как читать таблицу типов

Это таблица с вынесенными общими префиксами. Она одновременно служит входными данными приложения в конце документа.

- `@каталог` задаёт старый каталог относительно `addons/cogito/`. Первая колонка — точная основа `.gd` с учётом регистра. `:n` указывает строку объявления; значение по умолчанию — `:1`. Для безымянного скрипта `:1` указывает начало проверенного файла.
- Вторая колонка — существующий `class_name`; `-` означает отсутствие, `=` означает точное совпадение со следующим именем без маркера видимости.
- Третья колонка — предлагаемое имя. `+` означает public, отсутствие `+` — internal, `?` — решение требует подтверждения, `-` — удалить старую реализацию.
- Последняя колонка раскрывается по таблице маршрутов. Например, `cogito_door:4 CogitoDoor +Door door` означает `addons/cogito/CogitoObjects/cogito_door.gd:4` → публичный `Door` в `addons/daedalion/modules/interaction/door/door.gd`, M6.
- Для смешанного файла указан **первый основной преемник**, а не обещание механически перенести все строки в один класс. Снятие оставшегося фасада и дополнительных обязанностей описано после таблицы.

В маршрутах число — M-этап. Значение с точкой разворачивается в `addons/daedalion/modules/<domain>/<module>/`; значение с `/` — непосредственно под `addons/daedalion/`. Детальные маршруты внутри этапа предложены здесь. Назначение самих этапов взято из §F. M17 — квалификация результата, переносы файлов на него не отложены. [modularity-plan.md:329](modularity-plan.md:329), [modularity-plan.md:335](modularity-plan.md:335), [modularity-plan.md:341](modularity-plan.md:341), [modularity-plan.md:345](modularity-plan.md:345).

~~~routes
1 profile=core/profile edit=editor/profile
2 world=core/world entity=core/entity ident=network.identity session=network.session sim=network.simulation
3 motor=movement.motor input=input.actor predict=network.prediction debug=view.debug_draw
4 fx=view.effects rig=view.first_person ground=movement.ground
5 support=movement.support water=movement.swim ladder=movement.ladder gravity=movement.gravity contact=physics.contact
6 action=interaction.action aim=interaction.targeting device=interaction.device door=interaction.door lock=interaction.lock read=interaction.readable cine=interaction.cutscene dialog=interaction.dialogue scripted=physics.scripted_motion
7 stock=inventory.stock grid=inventory.grid box=inventory.container pick=inventory.pickup combine=craft.combine
8 quick=inventory.quickslot trade=economy.trade money=economy.wallet loot=inventory.loot
9 attr=survival.attribute damage=survival.damage life=survival.life safe=survival.safe_room light=survival.visibility
10 elem=element.reaction fluid=element.fluid
11 equip=combat.equipment flight=combat.projectile hit=combat.rewind gun=demo/equipment preview=editor/equipment export=editor/export
12 carry=physics.carry seat=transport.seat drive=transport.vehicle
13 npc=npc.actor patrol=npc.patrol sense=npc.perception corpse=npc.corpse step=audio.footstep sound=audio.noise
14 quest=quest.ledger flag=quest.condition journal=ui.journal hud=ui.hud menu=ui.menu opts=ui.preferences music=audio.playback loc=ui.localization flagedit=editor/quest locedit=editor/localization
15 save=save.generation del15=-
16 demo=demo/props entry=demo/entries del16=-
~~~

### 2.2. Все 375 скриптов

~~~types
@Assets/Shader
ConvertedStandardMaterial3D ConvertedMaterial ViewmodelConvertedMaterial fx
Material3DConversion Material3DConversion ViewmodelMaterialConverter fx
ShaderPrecompiler ShaderPrecompiler ViewEffectPrecompiler fx
ShaderSpace:3 ShaderSpace ViewEffectMaterialVolume fx
ViewmodelSpace:3 ViewmodelSpace FirstPersonViewmodelSpace rig
@Assets/VFX/Explosion_01
explosion - ExplosionDamageComponent damage
@Assets/VFX
vfx_mesh_overlay - EffectMeshOverlay fx
@CogitoNPC
cogito_body_drag:4 CogitoBodyDrag CorpseDragComponent corpse
cogito_npc CogitoNPC +NpcActor npc
cogito_npc_posture - NpcPostureController npc
cogito_npc_target_policy CogitoNpcTargetPolicy NpcTargetPolicy sense
cogito_patrol_path:4 CogitoPatrolPath +PatrolRoute patrol
cogito_patrol_point:4 CogitoPatrolPoint +PatrolPoint patrol
npc_authority_chart - NpcAuthorityChart npc
npc_state_processor:2 StateProcessor +NpcStateBehavior npc
@CogitoNPC/detection
detection_indicator:2 DetectionIndicator NpcDetectionWidget sense
hearing_detection:8 HearingDetection +NpcHearingSensor sense
hearing_indicator - NpcHearingWidget sense
sight_detection:7 SightDetection +NpcSightSensor sense
sight_indicator - NpcSightWidget sense
@CogitoNPC/npc_states
npc_investigate - NpcInvestigateBehavior npc
npc_state_alerted - NpcAlertBehavior npc
npc_state_attack - NpcAttackBehavior npc
npc_state_chase - NpcChaseBehavior npc
npc_state_idle - NpcIdleBehavior npc
npc_state_machine - NpcBehaviorController? npc
npc_state_move_to_random_pos - NpcWanderBehavior npc
npc_state_panic - NpcPanicBehavior npc
npc_state_patrol_on_path - NpcPatrolBehavior patrol
npc_state_searching - NpcSearchBehavior npc
@CogitoObjects
cogito_button:2 CogitoButton +PushButton device
cogito_container:2 CogitoContainer +StorageContainer box
cogito_door:4 CogitoDoor +Door door
cogito_keypad:2 CogitoKeypad +Keypad device
cogito_local_input_source CogitoLocalInputSource ActorCommandSampler input
cogito_loot_drop_container LootDropContainer +LootBag loot
cogito_lootable_container LootableContainer +LootContainer loot
cogito_movement_collision - MotorCollisionSolver support
cogito_movement_profile CogitoMovementProfile +MotorSettings motor
cogito_movement_state CogitoMovementState MotorState motor
cogito_movement_step CogitoMovementStep MotorStepRule motor
cogito_movement_tick - MotorTickController motor
cogito_object:4 CogitoObject +InteractableBody action
cogito_player:6 CogitoPlayer +ActorRig motor
cogito_player_advanced:6 CogitoPlayerAdvanced +CharacterMotor motor
cogito_player_command CogitoPlayerCommand +ActorCommand input
cogito_player_input_source CogitoPlayerInputSource +ActorCommandSource input
cogito_pressure_plate:2 CogitoPressureplate +PressurePlate device
cogito_projectile:7 CogitoProjectile +Projectile flight
cogito_respawn_point CogitoRespawnPoint +RespawnPoint life
cogito_security_camera:2 CogitoSecurityCamera +SecurityCamera light
cogito_sittable:2 CogitoSittable +Seat seat
cogito_snap_slot:3 CogitoSnapSlot +SnapSocket device
cogito_static_interactable:2 CogitoStaticInteractable +StaticInteractable action
cogito_switch:2 CogitoSwitch +DeviceSwitch device
cogito_turnwheel:2 CogitoTurnwheel +TurnWheel device
cogito_vehicle:2 CogitoVehicle +Vehicle drive
cogito_vendor - +Vendor trade
@Components/Attributes
cogito_attribute:2 CogitoAttribute +AttributeMeter attr
cogito_health_attribute CogitoHealthAttribute +HealthMeter life
cogito_light_meter_attribute CogitoLightmeter VisibilityLightSampler light
cogito_oxygen_attribute CogitoOxygenAttribute +OxygenMeter attr
cogito_sanity_attribute CogitoSanityAttribute +SanityMeter attr
cogito_stamina_attribute CogitoStaminaAttribute +StaminaMeter attr
cogito_visibility_attribute CogitoVisibilityAttribute +VisibilityMeter light
@Components/AutoConsumes
auto_consume:2 AutoConsume +AutoConsumeComponent attr
health_auto_consume HealthAutoConsume HealthAutoConsumeComponent attr
stamina_auto_consume StaminaAutoConsume StaminaAutoConsumeComponent attr
@Components
AutoPickUpZone:2 AutoPickUpZone +PickupZone pick
CurrencyCheckComponent CurrencyCheck TradeCostComponent trade
DynamicInputIcon DynamicInputIcon InputIconWidget hud
HitboxComponent HitboxComponent +DamageHitbox damage
ImpactAttributeDamage ImpactAttributeDamage ImpactDamageComponent damage
ImpactSounds ImpactSounds ImpactSoundComponent sound
LightzoneComponent - +LightZone light
LightzoneSwitchComponent - LightZoneSwitchComponent light
LootComponent:3 = +LootComponent loot
PlayerInteractionComponent PlayerInteractionComponent ActorActionController action
SafezoneComponent - +SafeRoomZone safe
@Components/Interactions/Addons
DialogicInteraction - DialogicInteractionComponent dialog
DialogueManagerInteraction - DialoguePluginInteractionComponent dialog
@Components/Interactions
BackpackComponent BackpackComponent BackpackPickupComponent pick
BasicInteraction - +UseInteractionComponent action
CarryableComponent CogitoCarryableComponent +CarryableComponent carry
CustomInteraction - +CustomActionComponent action
DualInteraction DualInteraction +DualActionComponent action
ExtendedPickupInteraction ExtendedPickupInteraction ItemPickupActionComponent pick
HoldInteraction HoldInteraction +HoldActionComponent action
InteractionComponent:3 = +InteractionComponent action
LockInteraction - +LockComponent lock
PickupComponent = +PickupComponent pick
ReadableComponent = +ReadableComponent read
SpinnerInteraction SpinnerInteraction +SpinnerComponent device
cogito_interaction_action CogitoInteractionAction +InteractionAction action
lockpick_interaction LockpickInteraction +LockpickComponent lock
@Components/LootTables
BaseLootTable = +LootTable loot
LootDropEntry LootDropEntry +LootEntry loot
@Components/PlayerInteraction
CarryHandler CarryHandler CarryController carry
InteractionTargeting InteractionTargeting InteractionTargetSelector aim
WieldableHandler WieldableHandler EquipmentController equip
@Components/Properties
cogito_actor_elements:7 CogitoActorElements ActorElementComponent elem
cogito_element_area:7 CogitoElementArea +ElementZone elem
cogito_element_debug_label:5 CogitoElementDebugLabel ElementDebugWidget elem
cogito_properties:7 CogitoProperties +ElementProperties elem
@Components/UI
UI_AttributeCircle - AttributeRingWidget hud
UI_AttributeComponent CogitoAttributeUi +AttributeWidget hud
UI_AttributeDisplay CogitoAttributeDisplay AttributeListView hud
UI_CurrencyComponent - WalletBalanceWidget hud
UI_ElementStatus:6 CogitoElementStatusHud ElementStatusWidget hud
UI_HintComponent - HudHintWidget hud
UI_HoldComponent UiHoldComponent InteractionHoldWidget hud
UI_ObjectNameComponent UiObjectNameComponent InteractionTargetNameWidget hud
UI_PromptComponent UiPromptComponent InteractionPromptWidget hud
Ui_StaminaAttribute - StaminaWidget hud
dynamic_bar CogitoDynamicBar AttributeBarWidget hud
ui_progress_wheel CogitoProgressWheel HudProgressRingWidget hud
@DemoScenes/DemoPrefabs/ElementStands
element_stand - DemoElementStand demo
@DemoScenes
main_menu_boot - DemoMainMenu entry
@DynamicFootstepSystem/Scripts
footstep_material_library FootstepMaterialLibrary +FootstepLibrary step
footstep_material_profile FootstepMaterialProfile +FootstepSettings step
footstep_surface = +FootstepSurface step
footstep_surface_detector FootstepSurfaceDetector FootstepSurfaceSensor step
@EasyMenus/Components
SaveSlotButton CogitoSaveSlotButton SaveSlotWidget menu
gamepad_bind_button GamepadBindButton GamepadBindingWidget opts
kbm_bind_button KbmBindButton KeyboardMouseBindingWidget opts
menu_separator - MenuSeparatorWidget menu
remap_entry RemapEntry InputBindingWidget opts
@EasyMenus/Scripts
OptionsTabMenu OptionsTabMenu OptionsPanel opts
SaveLoadMenu - SaveLoadPanel menu
cogito_death_screen CogitoDeathScreen DeathPanel menu
controller_echo_input_generator - MenuRepeatController menu
follow_focus_center - MenuFocusController menu
gamepad_closeable - MenuDismissComponent menu
input_map_updater - InputBindingController opts
main_menu_controller CogitoMainMenuController MainMenuPanel menu
main_menu_saveslot_manager - SaveSlotListView menu
menu_template_manager - MenuInputService menu
multiplayer_menu - MultiplayerPanel menu
multiplayer_roster - MultiplayerRosterPanel menu
option_button_input_propagator - MenuOptionInputComponent menu
options_constants OptionsConstants PreferenceDefaults opts
pause_menu_controller CogitoPauseMenu PausePanel menu
slider_w_labels - OptionSliderWidget opts
startup_loader - MenuPreferencesLoader menu
tab_menu CogitoTabMenu MenuTabPanel menu
@FloatableBody
floatable_body_3d FloatableBody3D +BuoyantBody fluid
floatable_player_3d FloatablePlayer3D SwimBuoyancyComponent fluid
fluid_area_3d:3 FluidArea3D +FluidZone fluid
fluid_interactor_3d FluidInteractor3D +FluidInteractionComponent fluid
@InventoryPD
CogitoQuickSlots CogitoQuickslots QuickslotController quick
cogito_inventory CogitoInventory +ItemStock stock
cogito_loot_generator:2 LootGenerator LootRollController loot
cogito_pickup - +ItemPickup pick
@InventoryPD/CustomResources
AmmoItemPD AmmoItemPD +AmmoItem equip
CombinableItemPD CombinableItemPD +RecipeItem combine
ConsumableEffect = +ConsumableEffect stock
ConsumableItemPD ConsumableItemPD +ConsumableItem stock
CurrencyItemPD CurrencyItemPD +CurrencyItem money
InventoryItemPD InventoryItemPD +ItemDefinition stock
InventorySlotPD InventorySlotPD +ItemStack stock
ItemValue ItemValue +ItemPrice trade
KeyItemPD KeyItemPD +KeyItem lock
WieldableItemPD WieldableItemPD +EquipmentItem equip
cogito_currency:2 CogitoCurrency +Currency money
@InventoryPD/Quickslots
cogito_ammo_quickslot_entry CogitoAmmoQuickslotEntry QuickslotAmmoBinding quick
cogito_item_quickslot_entry CogitoItemQuickslotEntry QuickslotItemBinding quick
cogito_quickslot_entry CogitoQuickslotEntry +QuickslotBinding quick
cogito_quickslot_set CogitoQuickslotSet +QuickslotSet quick
cogito_quickslot_view CogitoQuickslotView +QuickslotView quick
cogito_quickslot_wheel CogitoQuickslotWheel QuickslotWheelView quick
cogito_submenu_quickslot_entry CogitoSubmenuQuickslotEntry QuickslotSubmenuBinding quick
@InventoryPD/UiScenes
CogitoQuickslotContainer CogitoQuickslotContainer QuickslotCellWidget quick
InventoryUI InventoryUI +GridInventoryView grid
Slot InventorySlot GridCellWidget grid
SlotPanel SlotPanel GridSlotPanel grid
hot_bar_inventory - QuickslotBarView quick
inventory_interface CogitoInventoryInterface InventoryPanel grid
@Localization/scripts
language_select - LanguageSelectWidget loc
loc_resource_parser - TranslationResourceParser locedit
translation_key_dict TranslationKeyDict +TranslationKeySet loc
@Networking
cogito_net - +SessionService session
cogito_respawn_policy CogitoRespawnPolicy +RespawnPlacementPolicy life
cogito_travel_policy CogitoTravelPolicy - del16
dedicated_export - DedicatedExportPlugin export
dedicated_server - DedicatedServerBoot session
enet_transport - +SessionEnetTransport session
net_action_stream - ActionResultEndpoint action
net_actions - ActionAdmissionPolicy action
net_actor_hulls - ActorHullRegistry contact
net_ammo_exchange - AmmoExchangeController equip
net_animation - ScriptedAnimationView scripted
net_attributes - AttributeEndpoint attr
net_authority_movement - MotorAuthorityAdapter motor
net_avatar - SessionAvatar session
net_ballistic_path - BallisticPathRule flight
net_bodies - ContactBodyEndpoint contact
net_body_timeline - ContactPoseTimeline contact
net_carry - CarryGrantEndpoint carry
net_carry_trace - CarryTraceWriter carry
net_combat_events - CombatEventEndpoint equip
net_command_channel - ActorCommandChannel input
net_config - +ServerSettings session
net_contact_body - ContactBodyState contact
net_contact_grip - CarrySpringState carry
net_contact_push - ContactPushAccumulator contact
net_contact_set - ContactSet contact
net_contact_space - ContactQuerySpace contact
net_containers - ContainerGrantEndpoint box
net_corpse_codec - CorpsePoseCodec corpse
net_death - LifeEndpoint life
net_devices - DeviceGrantEndpoint device
net_door_motion - DoorMotionController door
net_element_state - ElementSnapshotCodec elem
net_elements - ElementEndpoint elem
net_entities - EntityBindingRegistry sim
net_external_impulses - ExternalImpulseHistory contact
net_feedback - ActionFeedbackLedger action
net_grid - GridTransactionController grid
net_grip_intent - CarryIntentCodec carry
net_hit_history - HitHistoryService hit
net_hit_query - HitHistoryQuery hit
net_hit_shape - +DamageShape damage
net_identity - +IdentityProvider ident
net_input_source - RemoteActorCommandSource input
net_interactions - InteractionEndpoint action
net_inventory - StockEndpoint stock
net_inventory_ui - GridCursorController grid
net_level_residency - - del16
net_lockpick - LockpickAttemptController lock
net_menu_api - SessionMenuService menu
net_movement_audio - MotorAudioController ground
net_npc_corpse NetNpcCorpse CorpseReplica corpse
net_npc_listeners - PerceptionListenerEndpoint sense
net_npc_state - NpcReplicaController npc
net_owner_state NetOwnerState OwnerCheckpointSnapshot predict
net_perception - PerceptionController sense
net_persistence - WorldSaveService save
net_players - SessionEntityEndpoint session
net_prediction - MotorPredictionController support
net_prediction_step - MotorReplayStep predict
net_profile_tools - PlayerRebindService save
net_profiles - PlayerRecordCodec save
net_projectiles - ProjectileEndpoint flight
net_quest_ledger - QuestLedgerState quest
net_quests - QuestEndpoint quest
net_reconnect_policy CogitoReconnectPolicy +ReconnectPlacementPolicy session
net_record_history - EntityRecordHistory sim
net_release_flight - CarryReleaseTrajectory carry
net_release_presentation - CarryReleaseView carry
net_room_clock - SimulationClock sim
net_roster - SessionRoster session
net_scripted_clips - ScriptedClipRegistry scripted
net_scripted_displacement - ScriptedDisplacementState scripted
net_scripted_room - ScriptedTrackRegistry scripted
net_seat_motion - SeatMotionState seat
net_seats - SeatGrantEndpoint seat
net_session - SessionEndpoint session
net_sim_profile - +SimulationCapability sim
net_sim_registry - SimulationBindingRegistry sim
net_snapshot - AvatarPoseTimeline predict
net_solo_import - - del15
net_spawner - SpawnEndpoint loot
net_stock - StockRevisionState stock
net_support_motion - SupportMotionTrack support
net_support_rotation - SupportRotationRule support
net_tick_budget - SessionTickBudget session
net_travel - - del16
net_vehicle_drive - VehicleDriveRule drive
net_vendor - VendorTransactionController trade
net_wield - EquipmentEndpoint equip
net_wield_materials - EquipmentMaterialConverter equip
net_wield_phase - EquipmentPhaseState equip
net_wield_profile - EquipmentSettingsReader equip
net_wield_view - EquipmentReplicaView equip
net_world_state - DeviceStateEndpoint device
net_world_write - WorldSaveWriter save
@PackedScenes
cogito_lockpick_minigame CogitoLockpickGame LockpickController lock
gravity_zone - +GravityZone gravity
laser_ray - LaserBeamView flight
@QuestSystem/Components
cogito_quest_updater CogitoQuestUpdater QuestUpdateComponent quest
quest_entry QuestEntry QuestEntryWidget journal
ui_quest_hud - QuestJournalView journal
@QuestSystem/CustomResources
cogito_quest:3 CogitoQuest +Quest quest
cogito_quest_group CogitoQuestGroup +QuestGroup quest
cogito_quest_objective:3 CogitoQuestObjective +QuestObjective quest
@QuestSystem/FlagInspector
flag_dropdown - QuestFlagDropdownWidget flagedit
flag_fetcher - QuestFlagCatalog flagedit
flag_inspector_plugin - QuestFlagInspectorPlugin flagedit
@QuestSystem/Flags
bool_flag:3 BooleanFlag +BooleanCondition flag
cogito_flag:5 CogitoFlag +QuestCondition flag
cogito_flag_group:5 CogitoFlagGroup +QuestConditionGroup flag
cogito_quest_context CogitoQuestContext +QuestContext flag
inventory_flag:3 InventoryFlag +HoldingsCondition flag
multi_flag_group:3 MultiFlagGroup +AllOfCondition flag
numeric_flag:3 NumericFlag +NumericCondition flag
single_flag_group:3 SingleFlagGroup +SingleCondition flag
world_flag:2 WorldFlag +WorldFlagAssignment flag
@QuestSystem/QuestGroups
active_quests_group ActiveQuestsGroup QuestActiveGroup quest
available_quests_group AvailableQuestsGroup QuestAvailableGroup quest
completed_quests_group CompletedQuestsGroup QuestCompletedGroup quest
failed_quests_group FailedQuestsGroup QuestFailedGroup quest
@QuestSystem
cogito_quest_manager - +QuestLedgerService quest
@SceneManagement
cogito_fade - MenuFadeView menu
cogito_level CogitoLevel +WorldContext world
cogito_level_host CogitoLevelHost - del16
cogito_persist_nodes - EntityRecordCollector save
cogito_persistent_id CogitoPersistentId +EntityIdentity entity
cogito_player_advanced_state CogitoPlayerAdvancedState MotorSaveRecord save
cogito_player_persistence - PlayerSaveService save
cogito_player_state CogitoPlayerState PlayerIdentityRecord save
cogito_save_index - SlotHistoryIndex save
cogito_save_slots - SaveSlotService save
cogito_scene - +WorldPlacement world
cogito_scene_manager - - del16
cogito_scene_persistence - OwnerSaveService save
cogito_scene_state CogitoSceneState WorldOwnerRecord save
cogito_scene_transitions - - del16
cogito_slot_files - SlotRecordReader save
cogito_slot_storage - GenerationStorage save
cogito_world_files - WorldGenerationStore save
cogito_world_record - WorldManifestRecord save
loading_screen - - del16
save_codec - SaveRecordCodec save
world_property_setter CogitoWorldPropertySetter WorldFlagComponent flag
@Scripts
CogitoGUI - HudLayoutView hud
bullet_decal_pool:4 = BulletDecalPool flight
cogito_attribute_zone - +AttributeZone attr
cogito_audio - +AudioPlaybackService music
cogito_credits - CreditsPanel menu
cogito_cutscene_trigger CogitoCutsceneTrigger +CutsceneTrigger cine
cogito_game_config - UserPreferencesService opts
cogito_hover_tool - DemoHoverComponent demo
cogito_hud CogitoHud +ActorHudView hud
cogito_meter:2 CogitoMeter +DeviceMeter device
cogito_music_layer:2 CogitoMusicLayer +MusicLayer music
cogito_music_state:2 CogitoMusicState +MusicCue music
cogito_physics CogitoPhysics +CollisionLayerSet world
cogito_point:3 CogitoPoint +PatrolMarker patrol
cogito_prompt_ui - SpatialPromptWidget aim
cogito_ragdoll CogitoRagdoll +CorpseBody corpse
cogito_ragdoll_skeleton_modifier CogitoRagdollSkeletonModifier CorpsePoseModifier corpse
cogito_rotator_tool - DemoRotationComponent demo
cogito_spawnzone - +SpawnZone loot
cogito_wieldable:2 CogitoWieldable +Equippable equip
cogito_world_state CogitoWorldState +WorldFlagSet flag
debug_line - DebugLineView debug
door_setter_zone - DoorPoseZone door
hazard_zone - +HazardZone damage
impact_zone = +ImpactZone damage
input_router - +ActorInputRouter input
interaction_raycast InteractionRayCast TargetRaySensor aim
interaction_shapecast InteractionShapeCast TargetShapeSensor aim
inventory_checker - ContainerItemCondition box
ladder_area Ladder +LadderZone ladder
object_noise ObjectNoise +NoiseEmitter sound
particle_controller - ParticleEffectController fx
player_animation_tree - MotorAnimationView rig
player_hud_manager CogitoPlayerHudManager PlayerHudView hud
scene_transition_zone - - del16
ui_wieldable_hud - EquipmentHudWidget equip
water_area WaterArea +WaterZone water
wieldables_sway - ViewmodelSwayController rig
@Theme
CogitoUiButton CogitoUiButton MenuButtonWidget menu
@Wieldables
grip_preview - EquipmentGripPreview preview
npc_wieldable:5 NpcWieldable NpcEquipmentComponent npc
third_person_grip - EquipmentGripPose equip
wieldable_consumable - ConsumableEquipment equip
wieldable_flashlight - FlashlightEquipment equip
wieldable_laser_rifle - DemoLaserRifle gun
wieldable_pickaxe - DemoPickaxe gun
wieldable_throwable - ThrowableEquipment equip
wieldable_toy_pistol - DemoToyPistol gun
@.
cogito_globals - ProfileBootController profile
cogito_plugin - ProfileEditorPlugin edit
cogito_settings:2 CogitoSettings +GameProfile profile
~~~

**Границы переноса и удаления:**

| Старый вход | Решение |
|---|---|
| `cogito_player`, `cogito_player_advanced`, `cogito_movement_*` | M3 извлекает rig, motor, команду и checkpoint. M4 получает наземные способности и камеру, M5 — воду, лестницу, уступ и опоры. Поздние домены извлекают экипировку, здоровье и транспорт. Остаток Advanced исчезает в M16. В `CharacterMotor` остаётся один commit тела за тик. [План:225](modularity-plan.md:225), [план:331](modularity-plan.md:331), [план:344](modularity-plan.md:344). |
| `PlayerInteractionComponent` | M6 получает адресуемое действие и targeting. Устаревший forwarding-блок удаляется. Состояние экипировки уходит в M11, carry — в M12. `ActorActionController` не наследует весь API PIC. [План:179](modularity-plan.md:179), [PlayerInteractionComponent.gd:342](../../addons/cogito/Components/PlayerInteractionComponent.gd:342), [PlayerInteractionComponent.gd:377](../../addons/cogito/Components/PlayerInteractionComponent.gd:377). |
| `cogito_settings`, `cogito_globals`, `cogito_plugin` | `GameProfile` — преемник выбора игры. Настройки звука, квестов, loot, пользовательских привязок и отладки уходят своим владельцам. `ProfileBootController` читает только вход в профиль. Редакторская точка подключения получает валидатор M1. [cogito_settings.gd:13](../../addons/cogito/cogito_settings.gd:13), [cogito_settings.gd:75](../../addons/cogito/cogito_settings.gd:75), [план:260](modularity-plan.md:260). |
| `net_players`, `net_world_state`, `net_spawner` | M2 сохраняет admission и адресацию сущностей. M6 получает состояния устройств, M8 — выдачу loot, M13 — spawn/remains NPC, M15 — долговечные записи. Доменные endpoints создаются из профиля. [net_players.gd:87](../../addons/cogito/Networking/net_players.gd:87), [net_spawner.gd:205](../../addons/cogito/Networking/net_spawner.gd:205), [net_spawner.gd:334](../../addons/cogito/Networking/net_spawner.gd:334), [план:120](modularity-plan.md:120). |
| `net_solo_import` | **Удалить, M15.** Старый импорт слота, подбор prefab и проекция Advanced прекращаются. Удержания предметов и резервирование runtime ID остаются у новых владельцев. [План:182](modularity-plan.md:182). |
| `cogito_travel_policy`, `net_travel`, `net_level_residency`, `cogito_level_host` | **Удалить, M16.** Это политика и механизм отдельных комнат, travel token, отдельный viewport и preload graph. Новые world boot, admission, безопасный spawn, recovery и независимые тестовые peers вводятся с M2. [План:185](modularity-plan.md:185), [cogito_level_host.gd:16](../../addons/cogito/SceneManagement/cogito_level_host.gd:16). |
| `scene_transition_zone`, `loading_screen`, `cogito_scene_transitions` | **Удалить, M16**, включая `LoadingScene.tscn` и оба демо-триггера. Начальная индикация, ошибки New/Load/death и fade переходят в boot/UI. [План:184](modularity-plan.md:184). |
| `cogito_scene_manager` | **Удалить фасад, M16.** К этому времени world/entity context, seat, menu и save уже имеют владельцев. `cogito_slot_files`, `cogito_save_slots`, `cogito_persist_nodes` — смешанные файлы: сохранить операции нового формата, удалить `.res`, pre-ID и fallback по пути. [cogito_scene_manager.gd:37](../../addons/cogito/SceneManagement/cogito_scene_manager.gd:37), [план:180](modularity-plan.md:180), [план:343](modularity-plan.md:343). |
| `SafezoneComponent`, старый NPC chart | Safe room реализовать заново в M9; общее хранилище принадлежит отдельному модулю. `cogito_npc_anim_tree_statemachine_old.tres` — кандидат `delete?` после проверки экспортных зависимостей. Та же осторожность нужна для `npc_state_machine.gd`: имя файла не доказывает отсутствие потребителей. [План:21](modularity-plan.md:21), [план:188](modularity-plan.md:188). |

### 2.3. Autoload, настройки, CLI и буквальные пути

В следующей машиночитаемой таблице для `autoload` справа указан **владелец после снятия глобальной регистрации**. Единственное сохранённое имя singleton — сторонний `InputHelper`. `-split` означает разбор фасада по таблице выше. В `path` строка `user://` без хвоста — разрешённая схема пути внешнего ресурса в codec. Это не отдельный создаваемый каталог. [project.godot:24](../../project.godot:24), [cogito_plugin.gd:15](../../addons/cogito/cogito_plugin.gd:15), [input_helper/plugin.gd:16](../../addons/input_helper/plugin.gd:16), [save_codec.gd:282](../../addons/cogito/SceneManagement/save_codec.gd:282).

~~~literals
autoload InputHelper InputHelper
autoload DebugLine view.debug_draw
autoload CogitoGlobals core/profile
autoload CogitoNet network.session
autoload CogitoGameConfig ui.preferences
autoload CogitoAudio audio.playback
autoload CogitoSceneManager -split
autoload CogitoQuestManager quest.ledger
autoload MenuTemplateManager ui.menu
autoload InputRouter input.actor
setting cogito/settings/settings_file framework/default_profile
cli --host --game-host
cli --server --game-server
cli --join --game-join
cli --config --game-server-config
cli --bind --game-bind
cli --port --game-port
cli --max-players --game-max-players
cli --save-dir --game-save-dir
cli --world --world
cli --autosave-seconds --game-autosave-seconds
cli --level-residency -
cli --level-grace-seconds -
cli --preload-levels -
cli --travel-timeout-seconds -
cli --profile-command --game-player-command
cli --import-slot -
cli --import-player -
cli --level -
cli --friendly-fire --game-friendly-fire
cli --solid-players --game-solid-players
cli --lag-compensation --game-lag-compensation
cli --max-rewind-ms --game-max-rewind-ms
cli --respawn-delay --game-respawn-delay-seconds
path user://options.cfg user://settings/preferences.cfg
path user://language.cfg user://settings/preferences.cfg
path user://carry_trace user://logs/carry
path user://net/server user://server
path user://net/identity.cfg user://identity/client.cfg
path user://net/recent_servers.cfg user://settings/recent_servers.cfg
path user://saves/ user://worlds/
path user:// user://
~~~

В runtime-коде обнаружены **23 различных литерала пользовательских CLI-флагов**. Двадцать перечислены в `CLI_FLAGS`; режимы запуска добавляют `--host`, `--server`, `--join`. Для нового мира добавить `--game-profile <id> --world-definition <id> --entry <id>`. `--world <run>` выбирает сохранённое прохождение. `--game-player-command` обслуживает персональные записи, в частности list/rebind. У флагов operator/server обновить также ключи `[server]`: нынешний parser получает их механической заменой `-` на `_`, что после добавления префикса `game-` уже не даёт имя поля. [net_config.gd:12](../../addons/cogito/Networking/net_config.gd:12), [net_config.gd:148](../../addons/cogito/Networking/net_config.gd:148), [main_menu_boot.gd:15](../../addons/cogito/DemoScenes/main_menu_boot.gd:15), [net_profile_tools.gd:52](../../addons/cogito/Networking/net_profile_tools.gd:52), [план:289](modularity-plan.md:289).

**ProjectSettings.** Найдены **12 различных ключей чтения** в собственном `.gd`. Здесь учтены константа собственного ключа и пять ключей, собираемых с префиксом `JOLT`. Настройки плагинов третьих сторон в число не входят.

| Старый ключ или раскрываемое семейство | Новый ключ | Источник |
|---|---|---|
| `cogito/settings/settings_file` | `framework/default_profile` | [project.godot:39](../../project.godot:39), [cogito_globals.gd:28](../../addons/cogito/cogito_globals.gd:28) |
| `application/run/main_scene` | то же имя Godot; обновить значение и dedicated override | [cogito_net.gd:96](../../addons/cogito/Networking/cogito_net.gd:96), [project.godot:15](../../project.godot:15) |
| `physics/3d/{default_gravity,default_gravity_vector,default_linear_damp,default_angular_damp,physics_engine}` | все пять сохраняют имя Godot | [net_contact_body.gd:112](../../addons/cogito/Networking/net_contact_body.gd:112), [net_contact_grip.gd:61](../../addons/cogito/Networking/net_contact_grip.gd:61) |
| `physics/jolt_physics_3d/simulation/{continuous_cd_movement_threshold,speculative_contact_distance,penetration_slop,baumgarte_stabilization_factor,position_steps}` | все пять сохраняют имя Jolt | [net_contact_body.gd:10](../../addons/cogito/Networking/net_contact_body.gd:10) |
| Запись `input/<input_name>` | ключ Godot; действия профиля ниже. Убрать сброс от имени `CogitoSettings` и дублированные сериализованные defaults | [cogito_settings.gd:331](../../addons/cogito/cogito_settings.gd:331), [cogito_game_config.gd:11](../../addons/cogito/Scripts/cogito_game_config.gd:11), [options_constants.gd:64](../../addons/cogito/EasyMenus/Scripts/options_constants.gd:64) |

При переключении демо также проверить **значения** `application/config/name`, `config/tags`, `config/icon`, `dotnet/project/assembly_name`, пути enabled plugins, предупреждений и цветов папок. Название игры задаёт проект-потребитель. Строка `project/assembly_name="Cogito"` находится вне секции `[cogito]`. [project.godot:13](../../project.godot:13), [project.godot:43](../../project.godot:43), [project.godot:59](../../project.godot:59), [project.godot:67](../../project.godot:67).

### 2.4. Действия и группы

Все **30** записей `[input]`; число после `:` — строка `project.godot`. `ui_next_tab` и `ui_prev_tab` оказались действиями проекта: в чистом `InputMap` того же Godot 4.7.2 оба отсутствуют, `ui_accept` присутствует. Для `action_primary` и `action_secondary` предложен общий контекст ввода: например, primary используется также вращателем, независимо от оружия. [project.godot:90](../../project.godot:90), [tab_menu.gd:46](../../addons/cogito/EasyMenus/Scripts/tab_menu.gd:46), [SpinnerInteraction.gd:112](../../addons/cogito/Components/Interactions/SpinnerInteraction.gd:112).

~~~actions
forward:92 movement_forward
back:98 movement_backward
left:104 movement_left
right:110 movement_right
jump:116 movement_jump
crouch:122 movement_crouch
sprint:128 movement_sprint
menu:134 menu_toggle
free_look:140 view_free_look
interact:146 interaction_use
interact2:152 interaction_use_alternate
action_primary:158 input_primary
action_secondary:164 input_secondary
inventory:170 inventory_open
inventory_move_item:176 inventory_move_item
inventory_rotate_item:182 inventory_rotate_item
inventory_use_item:188 inventory_use_item
inventory_drop_item:194 inventory_drop_item
inventory_assign_item:200 inventory_assign_item
quickslot_1:206 quickslot_select_1
quickslot_2:212 quickslot_select_2
quickslot_3:218 quickslot_select_3
quickslot_4:224 quickslot_select_4
reload:230 equipment_reload
change_ammo_type:236 equipment_cycle_ammo
ui_next_tab:242 menu_next_tab
ui_prev_tab:248 menu_previous_tab
quickslot_prev_wieldable:254 quickslot_previous_equipment
quickslot_next_wieldable:259 quickslot_next_equipment
quickslot_wheel:264 quickslot_open_wheel
~~~

Обнаружены **13 различных имён групп** по вызовам, константам и декларациям в `.tscn`. `-save`, `-attribute`, `-element` означают зарегистрированный capture соответствующего владельца; `-world`, `-entity` означают адресуемый контекст или регистрацию сущности. Остальные справа — предлагаемые авторские теги. Особенно важен один фактический дефект: контейнер регистрирует `lootable_container`, а offline-проверка уникальности ищет `lootable_containers`. Два написания должны дать одного владельца и один тест. [cogito_lootable_container.gd:74](../../addons/cogito/CogitoObjects/cogito_lootable_container.gd:74), [cogito_loot_generator.gd:126](../../addons/cogito/InventoryPD/cogito_loot_generator.gd:126).

~~~groups
Persist -save
save_object_state -save
cogito_save_attribute -attribute
cogito_element_state -element
CogitoLevelRoot -world
Player -entity
interactable interaction_target
external_inventory inventory_container
lootable_container inventory_loot_container
lootable_containers inventory_loot_container
loot_bag inventory_loot_bag
spawned_loot_items inventory_loot_item
water_area movement_water_zone
~~~

Источники остальных способов регистрации — [cogito_object.gd:91](../../addons/cogito/CogitoObjects/cogito_object.gd:91), [cogito_button.gd:65](../../addons/cogito/CogitoObjects/cogito_button.gd:65), [cogito_attribute.gd:18](../../addons/cogito/Components/Attributes/cogito_attribute.gd:18), [cogito_properties.gd:91](../../addons/cogito/Components/Properties/cogito_properties.gd:91), [cogito_level.gd:6](../../addons/cogito/SceneManagement/cogito_level.gd:6), [cogito_player_advanced.tscn:17751](../../addons/cogito/PackedScenes/cogito_player_advanced.tscn:17751), [cogito_loot_drop_container.gd:86](../../addons/cogito/CogitoObjects/cogito_loot_drop_container.gd:86), [net_spawner.gd:433](../../addons/cogito/Networking/net_spawner.gd:433), [water_area.gd:8](../../addons/cogito/Scripts/water_area.gd:8).

### 2.5. Среда и журналы

| Где | Старое → новое | Источник |
|---|---|---|
| Runtime, шесть переменных | `COGITO_{AUTHORITY_MOVEMENT,OWNER_PREDICTION,LAG_COMPENSATION,PREDICTION_DEBUG,NPC_DEBUG,CARRY_TRACE}` → `GAME_` с тем же хвостом. Первые две допускаются как диагностические переключатели только для профилей, у которых такое изменение роли допустимо. | [net_avatar.gd:178](../../addons/cogito/Networking/net_avatar.gd:178), [net_config.gd:35](../../addons/cogito/Networking/net_config.gd:35), [net_config.gd:90](../../addons/cogito/Networking/net_config.gd:90), [net_prediction.gd:146](../../addons/cogito/Networking/net_prediction.gd:146), [net_perception.gd:6](../../addons/cogito/Networking/net_perception.gd:6), [net_carry_trace.gd:11](../../addons/cogito/Networking/net_carry_trace.gd:11) |
| Только harness, ещё шесть | `COGITO_{FILE_BUS,FILE_ID,TEST_CONTROL,TEST_TICK_DELAY_MS,TEST_CARRY_STALL_OWNER,TEST_CARRY_STALL_MS}` → `GAME_` с тем же хвостом. Переменные платформы, например `XDG_DATA_HOME`, сохраняют имя. | [file_transport.gd:172](../../tests/net/file_transport.gd:172), [process_travel.gd:13](../../tests/net/process_travel.gd:13), [server_tick_probe.gd:20](../../tests/net/server_tick_probe.gd:20), [process_measure.gd:133](../../tests/net/process_measure.gd:133), [check_multiplayer.py:883](../../tools/check_multiplayer.py:883) |
| Запуск и нагрузка | `NET BOOT`, `NET READY`, `NET STOP`, `NET OVERLOAD`, `NET TICK`, `NET CONNECTED`, `NET KICK` → `[network.session] boot/ready/stopped/overloaded/tick/peer_connected/kick_result` соответственно | [dedicated_server.gd:11](../../addons/cogito/Networking/dedicated_server.gd:11), [dedicated_server.gd:37](../../addons/cogito/Networking/dedicated_server.gd:37), [net_tick_budget.gd:86](../../addons/cogito/Networking/net_tick_budget.gd:86), [net_persistence.gd:587](../../addons/cogito/Networking/net_persistence.gd:587), [cogito_net.gd:381](../../addons/cogito/Networking/cogito_net.gd:381) |
| Сохранение и оператор | `NET SAVE`, `NET FINAL SAVE`, `NET REBIND`, `NET PROFILE COMMAND`, `NET PROFILE`, `NET LIST OK` → `[save.generation] save_result/final_save_result/rebind_result/player_command_result/player_record/list_finished`. Динамический `NET <operation> request` → `operator_request_failed operation=…`. | [net_persistence.gd:314](../../addons/cogito/Networking/net_persistence.gd:314), [net_persistence.gd:632](../../addons/cogito/Networking/net_persistence.gd:632), [cogito_net.gd:404](../../addons/cogito/Networking/cogito_net.gd:404), [dedicated_server.gd:25](../../addons/cogito/Networking/dedicated_server.gd:25), [net_profile_tools.gd:68](../../addons/cogito/Networking/net_profile_tools.gd:68) |
| Отладка | `PR3 suspend` → `[network.prediction] suspended`; `NPC %s state=…` → `[npc.perception] sampled`; `COGITO_CARRY_TRACE ->` → `[physics.carry] trace_opened`. | [net_prediction.gd:270](../../addons/cogito/Networking/net_prediction.gd:270), [net_perception.gd:138](../../addons/cogito/Networking/net_perception.gd:138), [net_carry_trace.gd:69](../../addons/cogito/Networking/net_carry_trace.gd:69) |
| Остальные префиксы | `COGITO: <class>:` → ID фактического владельца; `CogitoNet:`, `CogitoGameConfig:`, `CogitoQuickSlots:`, `PIC:`, `Inventory item:`, `WARNING:` → соответственно session, preferences, quickslot, конкретный carry/equipment, stock, view/effects с отдельным уровнем сообщения. | [cogito_globals.gd:66](../../addons/cogito/cogito_globals.gd:66), [cogito_net.gd:364](../../addons/cogito/Networking/cogito_net.gd:364), [cogito_game_config.gd:229](../../addons/cogito/Scripts/cogito_game_config.gd:229), [CogitoQuickSlots.gd:99](../../addons/cogito/InventoryPD/CogitoQuickSlots.gd:99), [CarryHandler.gd:29](../../addons/cogito/Components/PlayerInteraction/CarryHandler.gd:29), [ConsumableEffect.gd:30](../../addons/cogito/InventoryPD/CustomResources/ConsumableEffect.gd:30), [ShaderSpace.gd:105](../../addons/cogito/Assets/Shader/ShaderSpace.gd:105) |

Операторские строки — машинный интерфейс. Harness сравнивает целую строку `NET READY port=…` и удаляет точный префикс `NET PROFILE ` перед JSON-декодированием. Обновлять producer и ожидающий процесс в одном этапе. [check_multiplayer.py:1024](../../tools/check_multiplayer.py:1024), [check_multiplayer.py:1839](../../tools/check_multiplayer.py:1839), [check_multiplayer.py:1853](../../tools/check_multiplayer.py:1853).

### 2.6. Файлы пользователя и имена записей

Пусть `W` — каталог прохождения: `user://worlds/<run>/` локально либо `<save_dir>/worlds/<run>/` у сервера. По умолчанию новый серверный `<save_dir>` — `user://server`. Пусть `G` — опубликованное поколение `W/current/`. Offline и multiplayer получают один внутренний формат. [План:232](modularity-plan.md:232), [план:236](modularity-plan.md:236).

| Сейчас | Предложение 2.0 |
|---|---|
| `user://saves/saves.data`, `.saves-index.next`, каталоги `temp`, autosave и ручного слота | `user://worlds/index.json`, временный `index.next.json`; `run_id`, выбранный слот и autosave — именованные ссылки на проверенные поколения. Имена слотов пользователя — данные. [cogito_scene_manager.gd:63](../../addons/cogito/SceneManagement/cogito_scene_manager.gd:63), [cogito_save_index.gd:41](../../addons/cogito/SceneManagement/cogito_save_index.gd:41), [save-format.md:68](../../docs/save-format.md:68). |
| `player_state.v2.json`, `player_<digest>.v2.json` | `G/players/<identity_digest>.json`, schema `save.generation.player_identity`. [cogito_slot_files.gd:17](../../addons/cogito/SceneManagement/cogito_slot_files.gd:17), [cogito_world_files.gd:138](../../addons/cogito/SceneManagement/cogito_world_files.gd:138). |
| `scene_<level root>.v2.json`, `scene_<token>.v2.json`, `scene_hash-<digest>.v2.json` | `G/owners/<owner_token>.json`, schema `save.generation.world_owner`; путь или отображаемое имя уровня не образует ключ. [cogito_slot_files.gd:21](../../addons/cogito/SceneManagement/cogito_slot_files.gd:21), [cogito_world_files.gd:140](../../addons/cogito/SceneManagement/cogito_world_files.gd:140). |
| `world.v2.json`, codec kind `world` | `G/manifest.json`, schema `save.generation.manifest`; digest, версия и generation — поля заголовка. Старый `cogito_world_record.gd` был общей обёрткой `fields` для всех трёх kinds. [cogito_world_files.gd:8](../../addons/cogito/SceneManagement/cogito_world_files.gd:8), [cogito_world_record.gd:1](../../addons/cogito/SceneManagement/cogito_world_record.gd:1). |
| `screenshot.png`, старый внешний `<player_prefix><slot>.png` | Для UI — `preview.png` у слота; внешний PNG по префиксу снять. `COGITO_player_state_*.res`, `COGITO_scene_state_*.res` и настраиваемые префиксы убрать. [cogito_save_slots.gd:86](../../addons/cogito/SceneManagement/cogito_save_slots.gd:86), [cogito_save_slots.gd:193](../../addons/cogito/SceneManagement/cogito_save_slots.gd:193), [cogito_slot_files.gd:25](../../addons/cogito/SceneManagement/cogito_slot_files.gd:25), [cogito_settings.gd:29](../../addons/cogito/cogito_settings.gd:29). |
| `.writing-<slot>`, `.ready-<slot>`, `.previous-<slot>`, `.damaged-<nonce>`, `writer-<pid>-<nonce>.lock` | Под `W` — `.writing_current`, `.ready_current`, `.previous_current`, `damaged_<nonce>`, `writer_<pid>_<nonce>.lock`. Сохранить критерии sealed/recoverable, порядок recovery и исключительное владение writer. [cogito_slot_storage.gd:2](../../addons/cogito/SceneManagement/cogito_slot_storage.gd:2), [cogito_world_files.gd:38](../../addons/cogito/SceneManagement/cogito_world_files.gd:38), [cogito_world_files.gd:104](../../addons/cogito/SceneManagement/cogito_world_files.gd:104). |
| `<save_dir>/identities.cfg`, `user://net/identity.cfg`, `recent_servers.cfg` | `<save_dir>/identity/registry.cfg`, `user://identity/client.cfg`, `user://settings/recent_servers.cfg`. Реквизиты хранятся вне записей игрока и списка публичных серверов. [net_identity.gd:4](../../addons/cogito/Networking/net_identity.gd:4), [net_identity.gd:12](../../addons/cogito/Networking/net_identity.gd:12), [net_menu_api.gd:10](../../addons/cogito/Networking/net_menu_api.gd:10). |
| `save.request`, `stop.request`, `kick.request`, `list.request`, `rebind.request` | `W/operator/<operation>.request`. Все пять вне `G`, в том числе `kick.request`, пропущенный в перечне в конце документации формата. [net_persistence.gd:535](../../addons/cogito/Networking/net_persistence.gd:535), [net_persistence.gd:573](../../addons/cogito/Networking/net_persistence.gd:573), [net_persistence.gd:592](../../addons/cogito/Networking/net_persistence.gd:592), [save-format.md:202](../../docs/save-format.md:202). |
| `user://options.cfg`, `user://language.cfg`, упомянутый в логе `user://entry.cfg` | Один `settings/preferences.cfg`, секции по функции. `entry.cfg` существует только в тексте сообщения; фактическое чтение и запись используют `language.cfg`. [options_constants.gd:8](../../addons/cogito/EasyMenus/Scripts/options_constants.gd:8), [language_select.gd:79](../../addons/cogito/Localization/scripts/language_select.gd:79), [language_select.gd:92](../../addons/cogito/Localization/scripts/language_select.gd:92). |
| `user://carry_trace/<pid>.jsonl`, `server.cfg` рядом с executable | `user://logs/carry/<pid>.jsonl`; `server.cfg` сохраняет расположение рядом с dedicated executable. [net_carry_trace.gd:60](../../addons/cogito/Networking/net_carry_trace.gd:60), [dedicated_server.gd:12](../../addons/cogito/Networking/dedicated_server.gd:12). |

**Поля и идентичность.** Это смена схемы, поэтому переименование поля не означает преобразование файла 1.x.

| Старое имя | Новый смысл и имя | Источник |
|---|---|---|
| `format="daedalion-save"`, `version`, `kind=player/scene/world/world_scene/profile` | `format="world_save"`, `format_version`, `schema_id`, `schema_version`; kinds переходят в три схемы поколения и записи модулей. Старый magic отвергается до изменения работающего мира. | [save_codec.gd:5](../../addons/cogito/SceneManagement/save_codec.gd:5), [save-format.md:9](../../docs/save-format.md:9), [save-format.md:185](../../docs/save-format.md:185) |
| `cogito_id`, `cogito_parent_id`, `cogito_persistent_id`, `cogito_authored_persist_ids`, `known_persist_ids` | `birth_entity_id`, `parent_entity_id`, авторские `placement_id` и `local_entity_id`, manifest `authored_entity_ids`. Отдельное поле `owner_id` допускает смену владельца. | [cogito_persist_nodes.gd:41](../../addons/cogito/SceneManagement/cogito_persist_nodes.gd:41), [cogito_persistent_id.gd:11](../../addons/cogito/SceneManagement/cogito_persistent_id.gd:11), [save-format.md:116](../../docs/save-format.md:116) |
| `cogito_destroyed_nodes`, `saved_destroyed_nodes`, `saved_nodes`, `saved_states`, `saved_element_states`, `saved_attribute_states` | `tombstones`, `entities`, `components`; схемы `element.reaction.state` и `survival.attribute.meter`. Старый относительный `path` компонента → объявленный `component_key`. | [cogito_scene_state.gd:6](../../addons/cogito/SceneManagement/cogito_scene_state.gd:6), [cogito_scene_persistence.gd:96](../../addons/cogito/SceneManagement/cogito_scene_persistence.gd:96), [cogito_scene_persistence.gd:132](../../addons/cogito/SceneManagement/cogito_scene_persistence.gd:132), [net_entities.gd:150](../../addons/cogito/Networking/net_entities.gd:150) |
| `player_inventory`, `player_quickslots`, `saved_wieldable_charges`, `interaction_component_state`, `player_attributes`, `player_currencies`, `world_dictionary` | `inventory.stock.contents`, `inventory.quickslot.bindings`, `combat.equipment.magazines`, `combat.equipment.equipped`, `survival.attribute.meter`, `economy.wallet.balance`, `quest.ledger.world_flags`. У каждой записи собственная версия и область. | [cogito_player_state.gd:6](../../addons/cogito/SceneManagement/cogito_player_state.gd:6) |
| `player_active_quests`, `player_completed_quests`, `player_failed_quests`, `quest_objective_states`, `player_active_quest_progression`, `saved_quest_progression`, `progression` | `quest.ledger.progress` с `quest_id`, `objective_id`, `state`, `receipts` и scope. Старые счётчики снять. | [cogito_player_state.gd:15](../../addons/cogito/SceneManagement/cogito_player_state.gd:15), [net_profiles.gd:49](../../addons/cogito/Networking/net_profiles.gd:49), [net_quest_ledger.gd:12](../../addons/cogito/Networking/net_quest_ledger.gd:12), [план:182](modularity-plan.md:182) |
| `player_state_savetime`, `player_state_slot_name`, `player_state_screenshot_file`, `player_current_scene`, `player_current_scene_path` | `saved_at_unix_s`, `slot_name`, `preview_file`, `world_definition_id`, `entry_id`. Стартовый definition и текущая позиция актёра — отдельные данные. | [cogito_player_state.gd:21](../../addons/cogito/SceneManagement/cogito_player_state.gd:21) |
| `player_uid`, `current_sittable_path`, `current_sittable_id`, сохранённые `camera_transform`, `eyes_transform`, `state_chart` | Старые UID и пути снять; `transport.seat.occupancy` хранит `seat_entity_id`; motor и способности сохраняют позу, режим, фазу и остатки в собственных схемах. Камера восстанавливает локальное представление. | [cogito_player_advanced_state.gd:6](../../addons/cogito/SceneManagement/cogito_player_advanced_state.gd:6), [cogito_player_advanced_state.gd:34](../../addons/cogito/SceneManagement/cogito_player_advanced_state.gd:34), [cogito_player_advanced_state.gd:43](../../addons/cogito/SceneManagement/cogito_player_advanced_state.gd:43) |
| MP `id`, `level`, `pose`, `neck`, `pitch`, `dead`, `respawn_remaining`, `last_seen`, `travel_zone` | `player_identity_id`, `owner_id`, `body_pose`, `neck_yaw_rad`, `look_pitch_rad`, `is_dead`, `respawn_remaining_s`, `last_seen_unix_s`; `travel_zone` снять. `peer_id`, `life_id`, `revision` остаются разными сетевыми величинами. | [net_profiles.gd:38](../../addons/cogito/Networking/net_profiles.gd:38), [net_session.gd:161](../../addons/cogito/Networking/net_session.gd:161) |
| MP `active`, `scenes`, `profiles`, `objects`, `perception`, `flights`, `bodies`, `containers`, `holdings` | `active_owner_id`, `owners`, `players`; остальные записи регистрируют `interaction`, `npc`, `combat`, `physics`, `inventory`. Единого центрального списка типов объектов не требуется. | [net_persistence.gd:383](../../addons/cogito/Networking/net_persistence.gd:383), [net_persistence.gd:451](../../addons/cogito/Networking/net_persistence.gd:451) |

В частности, `cogito_net_world`, `cogito_net_players`, `cogito_room_clock`, `cogito_actor_profile`, `cogito_contact`, `cogito_motion`, `cogito_replica_moving` — внутренние привязки runtime. Их назначения — типизированный world/session context, clock, simulation binding, contact handle, motion track и состояние реплики. `cogito_item_definition`, `cogito_item_drop`, `cogito_weapon_profile`, `cogito_npc_remains` переходят к `item_id`, виду spawn, настройкам экипировки и архетипу останков. Копировать эти ключи метаданных в публичную save schema опасно: один процесс подменил бы ими долговечную идентичность. [net_sim_registry.gd:56](../../addons/cogito/Networking/net_sim_registry.gd:56), [net_contact_space.gd:202](../../addons/cogito/Networking/net_contact_space.gd:202), [net_world_state.gd:59](../../addons/cogito/Networking/net_world_state.gd:59), [net_stock.gd:13](../../addons/cogito/Networking/net_stock.gd:13), [net_spawner.gd:7](../../addons/cogito/Networking/net_spawner.gd:7), [net_wield_profile.gd:5](../../addons/cogito/Networking/net_wield_profile.gd:5).

### 2.7. Сетевые ID и сообщения

Индекс в старом `WIRE_IDS` уже имеет протокольный смысл. `SCHEMA=2`, версия owner checkpoint — `6`, протокол — `28`. Сейчас digest использует версию checkpoint, schema и список `WIRE_IDS`. В 2.0 digest должен охватывать разрешённые схемы и существенные для симуляции настройки. Числа слева **только описывают протокол 28**. Номера 2.0 выдаются отдельным реестром, а смена wire-формата проходит через handshake. [net_sim_profile.gd:6](../../addons/cogito/Networking/net_sim_profile.gd:6), [net_owner_state.gd:11](../../addons/cogito/Networking/net_owner_state.gd:11), [net_session.gd:101](../../addons/cogito/Networking/net_session.gd:101), [docs/networking.md:501](../../docs/networking.md:501), [план:291](modularity-plan.md:291).

| Старый индекс | Строка | Предлагаемый ID |
|---:|---|---|
| 0 | `""` | reserved / invalid |
| 1 | `motion` | `movement.motor.motion` |
| 2 | `grip` | `physics.carry.grip` |
| 3 | `wield` | `combat.equipment.phase` |
| 4 | `seat` | `transport.seat.occupancy` |
| 5 | `contact` | `physics.contact.motion` |
| 6 | `impulse` | `physics.contact.impulse` |
| 7 | `displacement` | `physics.scripted_motion.displacement` |
| 8 | `carry_spring` | `physics.carry.spring` |

Есть ещё **отдельная** таблица `ActorCommand.Action`: от `LEFT` до `CONFIRM`, параллельный массив имён `ACTIONS` и бит release `0x80`. `CONFIRM` соответствует встроенному `ui_accept`. Новую action schema собирать из деклараций выбранного профиля; тестировать байты press/release, оси, короткий tap и digest. Локальная перенастройка кнопки не меняет wire ID. [cogito_player_command.gd:5](../../addons/cogito/CogitoObjects/cogito_player_command.gd:5), [cogito_player_command.gd:34](../../addons/cogito/CogitoObjects/cogito_player_command.gd:34), [cogito_player_command.gd:61](../../addons/cogito/CogitoObjects/cogito_player_command.gd:61).

Ниже — **все 58 объявлений `@rpc`**, у них 53 различных имени метода. Формат строки — старый файл в `Networking/`, новый владелец, затем пары `старый_метод:новое_сообщение`. Короткое правое имя присоединяется к владельцу через точку. `-` означает снятие. Это имена протокольных сообщений; GDScript-метод адаптера может называться `_receive_<message>`. Генератор печатает конкретную строку каждого объявления. Существующий путь `/root/CogitoNet/Session` и имена дочерних RPC-узлов тоже входят в миграцию. Предлагаемый фиксированный путь rendezvous внутри соответствующей multiplayer-ветви — `Session/Control`, игровые endpoints регистрирует профиль. [docs/networking.md:364](../../docs/networking.md:364), [cogito_net.gd:306](../../addons/cogito/Networking/cogito_net.gd:306), [net_players.gd:87](../../addons/cogito/Networking/net_players.gd:87), [net_session.gd:111](../../addons/cogito/Networking/net_session.gd:111), [net_interactions.gd:286](../../addons/cogito/Networking/net_interactions.gd:286).

~~~rpc
net_action_stream interaction.action _claim:claim _results:result_batch _receipt:receipt
net_bodies physics.contact _request_seeds:seed_request _baselines:baseline_batch _motion:motion_snapshot _sound:impact_event
net_carry physics.carry _owner:grant_snapshot
net_combat_events combat.equipment _reload:reload_event _event:combat_event _npc_event:npc_attack_event
net_containers inventory.container _closed:closed_event _content:stock_snapshot
net_death survival.life _dead_input:input_rejected _request:respawn_request _rejected:respawn_rejection
net_devices interaction.device _input_device:input_request _view:private_snapshot
net_elements element.reaction _actor_states:actor_snapshot_batch _world_states:world_snapshot_batch
net_interactions interaction.action _request:use_request _hint:hint_event _result:use_result
net_inventory inventory.stock _state:owner_snapshot _command:transaction_request _result:transaction_result
net_npc_listeners npc.perception _receive:listener_snapshot
net_players network.session _level_left:- _level_ready:world_ready _spawn:entity_spawn _wield_state:combat.equipment.public_snapshot _commands:input.actor.command_batch _poses:movement.motor.pose_batch _life_ready:survival.life.life_ready _apply_vitals:survival.attribute.meter_delta
net_projectiles combat.projectile _spawn:spawn _cleared:clearance_batch _remove:remove_event
net_quests quest.ledger _receive:ledger_update
net_roster network.session _subscribe:roster_subscription _receive:roster_snapshot
net_session network.session _hello:hello _challenge:challenge _answer:challenge_response _welcome:admitted _player_added:player_joined _player_removed:player_left _denied:admission_denied
net_travel - _preparing:- _load_room:- _loaded:- _departed:- _finished:- _notice:- _error:-
net_world_state interaction.device _baseline:baseline _ack:baseline_ack _delta:state_delta
~~~

### 2.8. Каталоги, демо, локализация

Под корнем старого аддона — **111 каталогов**, **270 `.tscn`**, из них **103 `.tscn` в `DemoScenes/`**. Для каталогов со смешанным содержимым результат — множество владельцев из таблицы типов. В частности, весь `Networking/` не переезжает в один `modules/network/`, а весь `PackedScenes/` — в один runtime-пакет. Ниже правила раскрытия карты; приложение печатает строку для каждого каталога и каждой демо-сцены. [modularity-plan.md:28](modularity-plan.md:28), [modularity-plan.md:74](modularity-plan.md:74), [DemoCogitoSettings.tres:4](../../addons/cogito/DemoScenes/DemoCogitoSettings.tres:4).

| Старый каталог | Владельцы и назначение |
|---|---|
| `CogitoObjects/`, `Components/`, `Scripts/`, `PackedScenes/` | Разобрать по типам §2.2. Например, `PackedScenes/door.tscn` → `modules/interaction/door/door.tscn`, `PackedScenes/gravity_zone.tscn` → `modules/movement/gravity/gravity_zone.tscn`; `PackedScenes/Pickups/` → authored pickup или демо-вариант. |
| `CogitoNPC/{detection,npc_states}`, `DynamicFootstepSystem/{Scripts,Assets,FootstepMaterialLibrary,FootstepProfiles}` | `npc/{actor,perception,patrol,corpse}` и `audio/footstep`. Для шагов аудио поверхности `Dirt/Grass/Stone/Wood` → `dirt/grass/stone/wood`. |
| `InventoryPD/{CustomResources,Inventories,Items,Quickslots,UiScenes}` | `inventory/{stock,grid,pickup,container,quickslot,loot}`, `craft/combine`, `economy/{wallet,trade}`, `combat/equipment`; экземпляры демонстрационных предметов и стартовых наборов → `demo/items`, `demo/inventories`. |
| `Components/{Attributes,AutoConsumes,LootTables,PlayerInteraction,Properties,UI,Interactions,Interactions/Addons}`, `FloatableBody/` | `survival/*`, `inventory/loot`, соответствующие action/carry/equip, `element/{reaction,fluid}`, `ui/hud`, `interaction/*`. Папка `Addons` становится конкретной интеграцией диалога. |
| `EasyMenus/{Components,Nodes,Scenes,Scripts}`, `Theme/` | `ui/{menu,preferences}`, дополнительные виджеты по владельцу, `ui/menu/theme/`. |
| `QuestSystem/{Components,CustomResources,Flags,QuestGroups,FlagInspector,Quests}` | `quest/{ledger,condition}`, `ui/journal`, `editor/quest`; `Quests/DemoSceneObjectives` и `Quests/DemoSceneQuests` → наборы под `demo/quests/`. |
| `SceneManagement/`, `Networking/`, `Wieldables/{.,Animations}` | World/entity contracts — core; persistence — `save/generation`; networking и combat — по строкам §2.2; анимации экипировки — `combat/equipment/animations`. |
| `Localization/{scripts,translation_keys_resources,po_files}` | `ui/localization`, `editor/localization`, каталог ключей и переводов. `cogito_{en,de}.po` → `en.po`, `de.po`; `cogito_loc.pot` → `messages.pot`; пересобрать `.mo`. `loc_keys_comon_hints.tres` → `hint_keys.tres`. |
| `DemoScenes/{DemoInventories,DemoMusic,DemoPrefabs,DemoPrefabs/ElementStands}` | `demo/{inventories,music,props,props/element_stands}`. Точки старта отдельно в `demo/entries`. |
| `Assets/{Animations,Audio,Fonts,Graphics,Materials,Models,Shader,Textures,UniversalAnimationLibrary,VFX,hdris}` | Демо-библиотеки → `demo/assets/<snake_path>`. Исключения по назначению — редакторские значки `editor/icons`, input/element/item icons у модуля, runtime shaders и VFX у использующего модуля. Для общей зависимости определить владельца по графу экспорта. `CogitoIconSeparated` → `icon_parts`, `GLTF format` → `gltf_format`, `Prototype Textures/PNG/Dark` → `prototype_textures/png/dark`. Имена авторов в атрибуции сохраняются. |
| Файлы в корне аддона | `plugin.cfg` → `addons/daedalion/plugin.cfg` с новым путём editor script; `CogitoSettings.tres` → профиль по умолчанию; `cogito_credit_list.txt` → `credits.txt`. `Cogito.svg`, `COGITO_icon.png`, `COGITO_banner.jpg`, `COGITO_Card_2026.png` → конкретные editor/demo artwork с нейтральными файловыми именами, например `editor/icons/plugin.svg`, `demo/branding/icon.png`, `banner.jpg`, `release_card_2026.png`. [plugin.cfg:3](../../addons/cogito/plugin.cfg:3), [project.godot:20](../../project.godot:20), [Readme.md:3](../../Readme.md:3), [Readme.md:58](../../Readme.md:58). |

**Карта всех демо-сцен в компактной форме.** Ветвь `DemoScenes/` меняется по таблице выше; расширение `.tscn` сохраняется. Три корневые сцены — `COGITO_0_MainMenu` → `demo_main_menu`, `COGITO_3_Lobby` → `lobby`, `COGITO_4_Laboratory` → `laboratory`. Первый basename согласован со скриптом `DemoMainMenu`. Вторая и третья сцены — самостоятельные точки старта M16. Снять также код, извлекающий отображаемое название разбором строки `COGITO_<номер>_…`. [project.godot:15](../../project.godot:15), [COGITO_0_MainMenu.tscn:5](../../addons/cogito/DemoScenes/COGITO_0_MainMenu.tscn:5), [net_travel.gd:572](../../addons/cogito/Networking/net_travel.gd:572), [план:18](modularity-plan.md:18).

В `DemoPrefabs/` индивидуальные замены — `ScrewInteractable` → `screw_interactable`, `SpinnerKnob` → `spinner_knob`, `Swing` → `swing`, `cogito_demo_hint` → `hint`, `cogito_sittable` → `seat`, `cogito_vehicle` → `vehicle`, `floor_dirt_3x_3_` → `floor_dirt_3x_3`, `target_destructable_quest` → `target_destructible_quest`, `wall_corner_rond` → `wall_corner_round`. Для **всех остальных** основ в `DemoPrefabs/` применяется `old → old` под `demo/props/`. В `ElementStands/` это семь сцен `element_crate`, `element_dummy`, `grass_patch`, `stand_cold`, `stand_fire`, `stand_poison`, `stand_water_shock` под `demo/props/element_stands/`. Это правило покрывает также все `ksi_*`, мебель и варианты дверей, без переименования авторских вариантов в класс `Door`. [ScrewInteractable.tscn:1](../../addons/cogito/DemoScenes/DemoPrefabs/ScrewInteractable.tscn:1), [wall_corner_rond.tscn:1](../../addons/cogito/DemoScenes/DemoPrefabs/wall_corner_rond.tscn:1), [stand_water_shock.tscn:1](../../addons/cogito/DemoScenes/DemoPrefabs/ElementStands/stand_water_shock.tscn:1).

**Локализация.** При чтении многострочных gettext-записей получаются **307 непустых различных `msgid` в английском, 307 в немецком и 222 в POT**. Объединение содержит 307 ключей, пересечение всех трёх — 222. Поэтому M14 должен сверять оба `.po`, `.pot`, ресурсы `keylist` и места использования. `DOOR_Open` → `interaction.door.open`, `BTN_Resume` → `ui.menu.resume`, `LAB_PauseMenu` → `ui.menu.pause_title`, `INPUT_move_forward` → `input.actor.move_forward`, `Authenticating…` → `network.session.authenticating`. Полный перечень с исходными строками выдаёт приложение. [loc_keys_common_interactions.tres:7](../../addons/cogito/Localization/translation_keys_resources/loc_keys_common_interactions.tres:7), [cogito_loc.pot:198](../../addons/cogito/Localization/po_files/cogito_loc.pot:198), [cogito_loc.pot:239](../../addons/cogito/Localization/po_files/cogito_loc.pot:239), [cogito_en.po:1311](../../addons/cogito/Localization/po_files/cogito_en.po:1311).

После нормализации сталкиваются **пять** пар. Четыре — `LAB_Last_save`/`LAB_last_save`, `LAB_Current Slot`/`LAB_current_slot`, `BTN_Back_to_Menu`/`BTN_back_to_menu`, `BTN_Quit`/`BTN_quit`. Предлагается один смысловой ключ на пару после проверки контекста и обоих переводов. Пятая — `Continue` и `Continue\n`: переводчик должен видеть различие, пока перенос строки не вынесен в layout. Числа, форматы и длинная английская фраза получают смысловой ключ на ревью; автоматически полученная основа — кандидат `?`. [cogito_en.po:167](../../addons/cogito/Localization/po_files/cogito_en.po:167), [cogito_en.po:453](../../addons/cogito/Localization/po_files/cogito_en.po:453), [cogito_en.po:903](../../addons/cogito/Localization/po_files/cogito_en.po:903), [cogito_en.po:1407](../../addons/cogito/Localization/po_files/cogito_en.po:1407).

### 2.9. Конфликты имён и совпадения по смыслу

**ClassDB.** Проверен локальный бинарник `4.7.2.stable.arch_linux.ed1daf0bf`, `ClassDB.get_class_list()` вернул **1051** имя. `Button`, `Container`, `Input`, `Resource`, `Animation`, `InputEvent`, `World3D` уже заняты. Поэтому `CogitoButton` → `PushButton`, `CogitoContainer` → `StorageContainer`, а для приёма ввода — `ActorInputRouter`. `Door`, `Inventory`, `Item`, `Interaction` отсутствуют в этой ClassDB. `Door` оправдан как публичный авторский тип. У трёх остальных велик риск совпадения с кодом игры, а значение слишком широкое: здесь уже нужны `ItemStock`, `ItemDefinition`, `ItemStack`, `InteractionAction`, `InteractionComponent`. Это разные виды риска, и CI должен сообщать их по-разному. Среди **223** различных global script names остальных `addons/` и `tests/` пересечений с основными предложениями также не найдено. На хосте следует повторять проверку с фактическим набором GDExtension и плагинов проекта. [CogitoButton](../../addons/cogito/CogitoObjects/cogito_button.gd:2), [CogitoContainer](../../addons/cogito/CogitoObjects/cogito_container.gd:2), [InventorySlot](../../addons/cogito/InventoryPD/UiScenes/Slot.gd:1), [план:17](modularity-plan.md:17).

**Совпадения по смыслу, которые простая проверка строк не обнаружит:**

| Сейчас | Разделение или объединение в 2.0 |
|---|---|
| `InventorySlotPD` и `InventorySlot` | Первый — данные стека, второй — отображение ячейки. `ItemStack` и `GridCellWidget` устраняют двусмысленность на границе save/UI. [InventorySlotPD.gd:1](../../addons/cogito/InventoryPD/CustomResources/InventorySlotPD.gd:1), [Slot.gd:30](../../addons/cogito/InventoryPD/UiScenes/Slot.gd:30). |
| `CogitoInventory` и `net_stock`; `InventoryUI` и `CogitoInventoryInterface` | У модели предметов, её ревизионной проекции, сетки и внешней панели разные обязанности. Один источник изменений — `ItemStock`; проекция — `StockRevisionState`; UI — `GridInventoryView` и `InventoryPanel`. [cogito_inventory.gd:1](../../addons/cogito/InventoryPD/cogito_inventory.gd:1), [net_stock.gd:152](../../addons/cogito/Networking/net_stock.gd:152), [InventoryUI.gd:1](../../addons/cogito/InventoryPD/UiScenes/InventoryUI.gd:1), [inventory_interface.gd:299](../../addons/cogito/InventoryPD/UiScenes/inventory_interface.gd:299). |
| `ConsumableItemPD.use` и `ConsumableEffect.use` | Оба проверяют цель и применяют `increase_attribute`. Оставить расчёт эффекта в `ConsumableEffect`; предмет координирует список эффектов, расход и presentation. [ConsumableItemPD.gd:20](../../addons/cogito/InventoryPD/CustomResources/ConsumableItemPD.gd:20), [ConsumableEffect.gd:17](../../addons/cogito/InventoryPD/CustomResources/ConsumableEffect.gd:17). |
| `PickupComponent`, `ExtendedPickupInteraction`, `cogito_pickup` | Общий commit подбора, отдельно варианты взаимодействия/быстрого использования и физический предмет `ItemPickup`. Повторную реализацию reload в extensible pickup убрать при переносе оборудования. [PickupComponent.gd:17](../../addons/cogito/Components/Interactions/PickupComponent.gd:17), [ExtendedPickupInteraction.gd:193](../../addons/cogito/Components/Interactions/ExtendedPickupInteraction.gd:193), [cogito_pickup.gd:1](../../addons/cogito/InventoryPD/cogito_pickup.gd:1). |
| `CogitoContainer`, `LootableContainer`, `LootDropContainer`; `CogitoQuickslots`, `CogitoQuickslotContainer`, `hot_bar_inventory` | Базовая модель контейнера, выдача loot и мешок разделяются. Для quickslot отдельно привязка, контроллер и bar/cell view. Число слотов задаёт модуль, а не HUD. [cogito_container.gd:56](../../addons/cogito/CogitoObjects/cogito_container.gd:56), [CogitoQuickSlots.gd:3](../../addons/cogito/InventoryPD/CogitoQuickSlots.gd:3), [hot_bar_inventory.gd:34](../../addons/cogito/InventoryPD/UiScenes/hot_bar_inventory.gd:34), [net_avatar.gd:93](../../addons/cogito/Networking/net_avatar.gd:93). |
| `net_profiles`, `net_sim_profile`, `CogitoMovementProfile`, будущий `GameProfile` | Соответственно `PlayerRecordCodec`, `SimulationCapability`, `MotorSettings`, `GameProfile`. Операторский «профиль игрока» в CLI называется `player`. [net_profiles.gd:38](../../addons/cogito/Networking/net_profiles.gd:38), [net_sim_profile.gd:27](../../addons/cogito/Networking/net_sim_profile.gd:27), [cogito_movement_profile.gd:1](../../addons/cogito/CogitoObjects/cogito_movement_profile.gd:1), [план:269](modularity-plan.md:269). |
| `CogitoPlayerAdvancedState`, `CogitoMovementState`, `NetOwnerState`, `net_snapshot` | `MotorSaveRecord`, `MotorState`, `OwnerCheckpointSnapshot`, `AvatarPoseTimeline`. Последний объект накапливает и интерполирует несколько образцов. [cogito_player_advanced_state.gd:39](../../addons/cogito/SceneManagement/cogito_player_advanced_state.gd:39), [net_owner_state.gd:11](../../addons/cogito/Networking/net_owner_state.gd:11), [net_snapshot.gd:100](../../addons/cogito/Networking/net_snapshot.gd:100). |
| Повторяющиеся enum и похожие сигналы | В `.gd` **70 именованных объявлений enum / 53 различных имени**, **229 объявлений signal / 181 различное имя**. `DropType` объявлен и на таблице, и на entry; `PromptPositionMode` повторяется у устройств. Сверить значения и авторинг перед сведением в общий контракт. `door_state_changed` и `object_state_updated` сообщают о разных вещах — положении двери и представлении подсказки. | 
| `on_quick_press`, `on_hold_complete`, `is_being_held`, `options_have_changed` | `quick_pressed`, `hold_finished`, `hold_progress_changed`, `preferences_changed`. Ревью остальных сигналов должно учитывать эмиттер и момент события, особенно при restore. [DualInteraction.gd:4](../../addons/cogito/Components/Interactions/DualInteraction.gd:4), [HoldInteraction.gd:6](../../addons/cogito/Components/Interactions/HoldInteraction.gd:6), [cogito_game_config.gd:3](../../addons/cogito/Scripts/cogito_game_config.gd:3). |

Примеры повторов enum и двух разных уведомлений двери видны непосредственно в [BaseLootTable.gd:3](../../addons/cogito/Components/LootTables/BaseLootTable.gd:3), [LootDropEntry.gd:3](../../addons/cogito/Components/LootTables/LootDropEntry.gd:3), [cogito_door.gd:9](../../addons/cogito/CogitoObjects/cogito_door.gd:9), [cogito_door.gd:19](../../addons/cogito/CogitoObjects/cogito_door.gd:19), [cogito_turnwheel.gd:12](../../addons/cogito/CogitoObjects/cogito_turnwheel.gd:12).

**Вложенные типы.** В 375 файлах есть ещё **26** объявлений `class`, включая `Observation` внутри `Ledge`. Они не входят в число 183 глобальных `class_name`. Приложение содержит поимённую карту всех 26. Для 25 предлагаемых самостоятельных имён также не обнаружено пересечений с 366 основными или с проверенной ClassDB. Комнатный `LevelViewport` удаляется. Способности из старого `movement_step` получают свои правила на M3–M5, `SprintStaminaRule` сверяется с владельцем stamina в M9. [cogito_movement_step.gd:83](../../addons/cogito/CogitoObjects/cogito_movement_step.gd:83), [cogito_movement_step.gd:343](../../addons/cogito/CogitoObjects/cogito_movement_step.gd:343), [net_contact_space.gd:17](../../addons/cogito/Networking/net_contact_space.gd:17), [net_owner_state.gd:134](../../addons/cogito/Networking/net_owner_state.gd:134), [cogito_level_host.gd:16](../../addons/cogito/SceneManagement/cogito_level_host.gd:16).

## 3. Вопросы (решены 2026-12-03: всё по рекомендациям, autoload — `Framework`)

| Вопрос | Варианты | Рекомендуемое решение |
|---|---|---|
| Какой корень показать в Project Settings? | `framework`, `game`, `fw` | **`framework`**. Самое понятное имя для единственного bootstrap-ключа. |
| Какое написание закрепить в типах? | `Behavior` или `Behaviour` | **`Behavior`**. Применить в том числе к иллюстративному `ZombieGrabBehaviour` из плана. |
| Как называть публичный тип при конфликте? | Предметное уточнение, общий `Game`-префикс, освобождение имени за счёт менее публичного типа | **Предметное уточнение** — `PushButton`, `StorageContainer`. Для свободного и важного авторского имени оставить `Door`. |
| Как назвать модуль уступа до публикации ID? | `movement.ledge`, `movement.ledge_climb` | **`movement.ledge_climb`**. Оно обозначает конкретную способность, оставляя место для иных взаимодействий с уступом. В §C5 используется более короткий вариант. [План:254](modularity-plan.md:254). |
| Какой внешний префикс выбрать оператору? | `GAME_` / `--game-`, `FW_` / `--fw-`, имена без общего префикса | **`GAME_` / `--game-`**, с четырьмя профильными аргументами §D в приведённом там написании. |
| Как называть грань между reusable и demo-контентом? | Конкретное имя в `demo/`, префикс `Demo` у каждого файла, префикс только у глобальных demo-типов | **Префикс только у глобальных demo-типов**, обычные сцены `lobby.tscn`, `laboratory.tscn`. |
| Нужен ли собственный глобальный bootstrap? | Ноль собственных autoload, один загрузчик | **Решено: один тонкий autoload `Framework`** (вариант C). Ноль autoload отклонён: запуск отдельной сцены (F6) и `@tool`-скрипты потребовали бы обвязки в каждой сцене. |

### Приложение. Воспроизведение

Python 3, стандартная библиотека. Из корня снимка команда `python -B /tmp/names_scan.py docs/dev/naming.md` читает блоки данных этого документа и выдаёт JSON Lines в stdout. Для отдельной копии документа можно передать её абсолютный путь. Второй, необязательный аргумент — JSON-массив строк из `ClassDB.get_class_list()` нужной сборки движка.

Существующие пути, строки, объявления, RPC, ключи настроек, действия, группы, каталоги и gettext-записи сканируются с диска. Предложенные назначения читаются из таблиц: архитектурное решение о владельце нельзя восстановить из старого basename. Добавленный, пропавший или пропущенный `.gd`, незнакомый RPC и непокрытая группа останавливают проверку. Для нового снимка сдвиг строки также будет виден. Для `folder` перечисляются владельцы скриптов и предлагаемый маршрут остальных ассетов; итоговую принадлежность разделяемых ресурсов проверяет импорт/export. Для свободного gettext-текста и семантики сигналов `?` оставляет решение ревьюеру.

```python
import ast
import json
import re
import sys
from collections import defaultdict
from pathlib import Path

A = Path("addons/cogito")
B = Path("addons/daedalion")
document = Path(sys.argv[1]).read_text() if len(sys.argv) > 1 else sys.stdin.read()


def read(path):
    return path.read_text(encoding="utf-8-sig")


def snake(value):
    value = re.sub(r"([A-Z]+)([A-Z][a-z])", r"\1_\2", value)
    value = re.sub(r"([a-z0-9])([A-Z])", r"\1_\2", value)
    return re.sub("[^a-z0-9]+", "_", value.lower()).strip("_")


def emit(kind, ref, old, new, *extra):
    print(json.dumps([kind, str(ref), old, new, *extra], ensure_ascii=False))


def block(tag):
    return re.search(
        r"^~~~" + tag + r"\n(.*?)^~~~$", document, re.M | re.S
    )[1].strip().splitlines()


def pairs(lines):
    return dict(line.split(None, 1) for line in lines)


routes = {}
for row in block("routes"):
    stage, *entries = row.split()
    for entry in entries:
        key, value = entry.split("=")
        folder = value if "." not in value else "modules/" + value.replace(".", "/")
        routes[key] = int(stage), folder

choices = {}
for row in block("types"):
    if row.startswith("@"):
        folder = Path(row[1:])
        continue
    stem, old, new, route = row.split()
    name, _, line = stem.partition(":")
    path = A / folder / (name + ".gd")
    assert path not in choices, path
    choices[path] = old, new, route, int(line or 1)

actions = {k.split(":")[0]: v for k, v in pairs(block("actions")).items()}
groups = pairs(block("groups"))
rpc = {}
for row in block("rpc"):
    stem, owner, *entries = row.split()
    for entry in entries:
        old, new = entry.split(":")
        rpc[stem, old] = new if new == "-" or "." in new else owner + "." + new

literal = defaultdict(dict)
for row in block("literals"):
    category, old, new = row.split()
    literal[category][old] = new

inner = dict(entry.split(":") for entry in """
Volumes:MotorVolumeObservation Contact:MotorContactObservation
Ledge:LedgeClimbRule Observation:LedgeClimbObservation Roll:LandingRollRule
Climb:LadderClimbRule Swim:SwimRule Ground:GroundMovementRule Jump:JumpRule
Slide:SlideRule Posture:MotorPostureRule Stairs:StairStepRule Stamina:SprintStaminaRule
StepResult:MotorStepResult Floater3D:BuoyancyPoint InventoryState:StockTransactionState
Hull:ObservedActorHull HeadLook:AvatarHeadLookState Proxy:ContactBodyProxy
Footing:ContactFooting Sample:HitShapeSample Reader:OwnerCheckpointReader
Track:ScriptedClipTrack LevelViewport:- PreparedSlot:PreparedGeneration Line:DebugLineSegment
""".split())
signals = dict(entry.split(":") for entry in """
on_input:input_received mouse_movement:mouse_moved on_quick_press:quick_pressed
on_hold_complete:hold_finished interaction_complete:interaction_finished
options_have_changed:preferences_changed windowed_resolution_has_changed:window_resolution_changed
is_being_held:hold_progress_changed object_state_updated:interaction_prompt_changed
lock_state_updated:lock_prompt_changed
""".split())

native_names = set(json.loads(read(Path(sys.argv[2])))) if len(sys.argv) > 2 else set()
found = defaultdict(set)
classes = set()
folders = defaultdict(set)
rpcs_seen = set()


def literal_hit(kind, path, number, key):
    found[kind].add(key)
    new = literal[kind].get(key, key)
    if kind == "env":
        new = key.replace("COGITO_", "GAME_", 1)
    if kind == "group":
        new = groups[key]
    if kind == "input":
        new = actions[key]
    emit(kind, f"{path}:{number}", key, new)


patterns = {
    "signal": r"^[ \t]*signal\s+(\w+)",
    "enum": r"^[ \t]*enum\s+(\w+)",
    "nested": r"^[ \t]*class\s+(\w+)",
    "rpc": r"^@rpc\([^\n]*\)\s*\nfunc\s+(\w+)",
    "env": r'"(COGITO_[A-Z_]+)"',
    "cli": r'"(--[a-z][\w-]*)"',
    "path": r'"(user://[^"\n]*)"',
    "setting": r'ProjectSettings\.get_setting\(\s*"([^"]+)"',
    "root_setting": r'^const COGITO_SETTINGS_PROJECT_SETTING\s*:?=\s*"([^"]+)"',
    "jolt": r'get_setting\(\s*JOLT \+ "([^"]+)"',
    "group": (
        r'(?:\b(?:add_to_group|remove_from_group|is_in_group|get_nodes_in_group|'
        r'get_first_node_in_group)\(\s*|\b(?:first_node_in_group|nodes_in_group)'
        r'\([^,\n]+,\s*)&?"([^"]+)"'
    ),
    "group_const": r'^const (?:SAVE_GROUP|HOSTED_ROOT|ELEMENT_STATE_GROUP)\s*:?=\s*&?"([^"]+)"',
    "log": r'"(NET (?:[A-Z]+(?: [A-Z]+)*)?|COGITO:|PR3 suspend|NPC %s|PIC:|WARNING:|COGITO_CARRY_TRACE ->|Cogito[A-Za-z]+:)',
    "brand_key": r'&?"((?:cogito|daedalion)_[a-z][a-z0-9_]*)"',
}
declaration = re.compile(r"^(?:@\w+[ \t]+)*class_name[ \t]+(\w+)", re.M)
files = sorted(A.rglob("*.gd"))
assert set(files) == choices.keys(), set(files) ^ choices.keys()
for path in files:
    source = read(path)
    lines = source.splitlines()
    declared = declaration.search(source)
    old = declared[1] if declared else "-"
    number = 1 + source.count("\n", 0, declared.start(1)) if declared else 1
    expected, proposed, route, evidence = choices[path]
    name = proposed.strip("+?")
    assert (old, number) == (name if expected == "=" else expected, evidence), path
    stage, folder = routes[route]
    dest = "-" if name == "-" else str(B / folder / (snake(name) + ".gd"))
    if name != "-":
        assert name not in classes | native_names, name
        classes.add(name)
        for parent in path.parents:
            if parent == A:
                break
            folders[parent].add(folder)
    emit("script", f"{path}:{number}", old, dest, proposed, stage)
    for kind, pattern in patterns.items():
        for match in re.finditer(pattern, source, re.M):
            key = match[1]
            i = 1 + source.count("\n", 0, match.start(1))
            if lines[i - 1].lstrip().startswith("#"):
                continue
            if kind == "rpc":
                rpcs_seen.add((path.stem, key))
                emit(kind, f"{path}:{i}", key, rpc[path.stem, key])
            elif kind in {"signal", "enum", "nested", "brand_key", "log"}:
                if kind == "nested":
                    value = inner[key]
                elif kind == "signal":
                    value = signals.get(key, key + "?")
                elif kind == "enum":
                    value = {"CogitoSceneLoadMode": "-", "BehaviourState": "NpcBehaviorState"}.get(
                        key, key + "?"
                    )
                else:
                    value = proposed  # Владелец строки или метаданных.
                emit(kind, f"{path}:{i}", key, value)
            else:
                category = {
                    "group_const": "group", "root_setting": "setting", "jolt": "setting"
                }.get(kind, kind)
                if kind == "jolt":
                    key = "physics/jolt_physics_3d/simulation/" + key
                literal_hit(category, path, i, key)
assert rpcs_seen == rpc.keys()

project = Path("project.godot")
section = ""
for i, line in enumerate(read(project).splitlines(), 1):
    if line.startswith("["):
        section = line.strip("[]")
    elif section in ("input", "autoload") and (m := re.match(r"^([\w/]+)=", line)):
        literal_hit(section, project, i, m[1])

for path in sorted(A.rglob("*.tscn")):
    for i, line in enumerate(read(path).splitlines(), 1):
        for names in re.findall(r"\bgroups=\[([^\]]*)\]", line):
            for key in re.findall(r'"([^"]+)"', names):
                literal_hit("group", path, i, key)
assert found["group"] == groups.keys() and found["input"] == actions.keys()
for key in ("cli", "autoload", "path"):
    assert found[key] == literal[key].keys(), key

for base in ("tests", "tools"):
    for path in sorted(Path(base).rglob("*")):
        if path.suffix not in {".gd", ".py", ".sh"}:
            continue
        for i, line in enumerate(read(path).splitlines(), 1):
            for key in re.findall(r"\bCOGITO_(?:TEST_[A-Z_]+|FILE_BUS|FILE_ID)\b", line):
                literal_hit("env", path, i, key)


def translated(key):
    owners = {
        "DOOR": "interaction.door", "KEYPAD": "interaction.device", "SEAT": "transport.seat",
        "SWITCH": "interaction.device", "INTERACT": "interaction.action",
        "ATTR": "survival.attribute", "QUEST": "quest.ledger", "INPUT": "input.actor",
        "BTN": "ui.menu", "LAB": "ui.menu", "TAB": "ui.preferences",
        "INVENTORY": "inventory.stock", "HINT": "ui.hud",
    }
    exact = {"LAB_PauseMenu": "ui.menu.pause_title", "English": "ui.localization.language_english",
             "Authenticating…": "network.session.authenticating"}
    if key in exact:
        return exact[key]
    prefix, sep, rest = key.partition("_")
    stem = snake(rest if sep and prefix in owners else key)
    if not stem or stem[0].isdigit():
        stem = "value_" + stem
    return owners.get(prefix, "ui.localization") + "." + stem + ("" if prefix in owners else "?")


for path in sorted((A / "Localization/po_files").glob("*")):
    if path.suffix not in (".po", ".pot"):
        continue
    lines = read(path).splitlines()
    for i, line in enumerate(lines):
        if line.startswith("msgid "):
            parts = [line[6:]]
            j = i + 1
            while j < len(lines) and lines[j].startswith('"'):
                parts.append(lines[j])
                j += 1
            key = "".join(ast.literal_eval(x) for x in parts)
            if key:
                emit("msgid", f"{path}:{i + 1}", key, translated(key))


def asset_dir(rel):
    if not rel.parts:
        return "demo/branding"
    top, *tail = rel.parts
    norm = [snake(x).replace("cogito_icon_separated", "icon_parts") for x in tail]
    special = {
        "Assets/Graphics/Editor": "editor/icons",
        "Assets/Graphics/InputIcons": "modules/input/actor/icons",
        "Assets/Graphics/ElementIcons": "modules/element/reaction/icons",
        "Assets/Graphics/ItemIcons": "modules/inventory/stock/icons",
        "Assets/Shader": "modules/view/effects",
        "InventoryPD/Quickslots": "modules/inventory/quickslot",
        "InventoryPD/UiScenes": "modules/inventory/grid",
        "InventoryPD/Items": "demo/items", "InventoryPD/Inventories": "demo/inventories",
        "Localization/po_files": "modules/ui/localization/catalogs",
        "Localization/translation_keys_resources": "modules/ui/localization/keys",
        "Wieldables/Animations": "modules/combat/equipment/animations",
    }
    if str(rel) in special:
        return special[str(rel)]
    if top == "DemoScenes":
        if not tail:
            return "demo/entries"
        names = {"DemoMusic": "music", "DemoInventories": "inventories", "DemoPrefabs": "props"}
        return "/".join(["demo", names[tail[0]], *norm[1:]])
    if top == "Assets":
        return "/".join(["demo/assets", *norm])
    if top == "DynamicFootstepSystem":
        return "/".join(["modules/audio/footstep", *norm])
    if top == "QuestSystem" and tail[:1] == ["Quests"]:
        return "/".join(["demo/quests", *norm[1:]])
    if top == "PackedScenes" and tail[:1] == ["Pickups"]:
        return "modules/inventory/pickup"
    return {
        "Theme": "modules/ui/menu/theme", "InventoryPD": "modules/inventory/stock",
        "EasyMenus": "modules/ui/menu", "Localization": "modules/ui/localization",
        "Wieldables": "modules/combat/equipment", "PackedScenes": "demo/prefabs",
        "QuestSystem": "modules/quest/ledger",
    }.get(top)


def demo_stem(stem):
    return {
        "COGITO_0_MainMenu": "demo_main_menu", "COGITO_3_Lobby": "lobby",
        "COGITO_4_Laboratory": "laboratory", "cogito_sittable": "seat",
        "cogito_demo_hint": "hint", "cogito_vehicle": "vehicle",
        "target_destructable_quest": "target_destructible_quest",
        "wall_corner_rond": "wall_corner_round",
    }.get(stem, snake(stem))


for path in sorted(p for p in A.rglob("*") if p.is_dir()):
    rel = path.relative_to(A)
    owners = set(folders[path])
    fallback = asset_dir(rel)
    if fallback:
        owners.add(fallback)
    emit("folder", path, rel.as_posix(), [str(B / q) for q in sorted(owners)])
for path in sorted((A / "DemoScenes").rglob("*.tscn")):
    folder = asset_dir(path.parent.relative_to(A))
    emit("demo", f"{path}:1", path.name, str(B / folder / (demo_stem(path.stem) + ".tscn")))

# Проверить другие установленные GDScript-типы, не навязывая им стиль проекта.
other = {}
for root in (Path("addons"), Path("tests")):
    for path in sorted(root.rglob("*.gd")):
        if path.is_relative_to(A):
            continue
        for match in declaration.finditer(read(path)):
            other[match[1]] = str(path)
nested_names = {v for v in inner.values() if v != "-"}
assert len(nested_names) == sum(v != "-" for v in inner.values())
assert not classes & nested_names
assert not (classes | nested_names) & (native_names | other.keys())
```

Для получения массива ClassDB на хосте достаточно отдельного GDScript в пустом проекте той же версии. Он печатает JSON в stdout. Именно перечень движка, а не поиск слова в документации, позволяет отличить занятый `Container` от свободного `Door`.

```gdscript
extends MainLoop

func _initialize() -> void:
	print(JSON.stringify(ClassDB.get_class_list()))

func _process(_delta: float) -> bool:
	return true
```

Граница проверки — статические исходники, текстовые ресурсы и фактически зарегистрированные классы данной сборки. Вычисляемые во время игры имена, бинарные ресурсы, зависимости сторонней игры и фактическую пригодность нового имени в экспортированной сцене подтверждают проверки соответствующего этапа. Это особенно существенно для старого NPC chart, разделяемых shader/material assets и пяти коллизий переводов.
