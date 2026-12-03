# Модули и профили

Модуль описывает набор возможностей, который автор может включить в игру. Сохраните ресурс `ModuleManifest` в каталоге модуля, например в `addons/daedalion/modules/movement/motor/manifest.tres`. Для собственных каталогов задайте массив путей в Project Settings → Framework → Module Roots. При компиляции каталог сканируется рекурсивно. Манифест ссылается на фабрики путями или UID. Компилятор проверяет их существование и возвращает пути в порядке сборки. При старте контекст загружает фабрики выбранных роли и области.

## Манифест

| Поля | Что задать |
|---|---|
| `id`, `version` | Стабильный ID вида `movement.motor` и SemVer, например `1.2.0`. |
| `settings_type`, `settings_schema` | Экземпляр подкласса `ModuleSettings` с экспортированными значениями по умолчанию. Каждому полю сопоставьте `simulation` или `presentation`. M1 принимает bool, int, конечный float и String. |
| `depends`, `conflicts` | Словарь ID → ограничение версии и массив несовместимых ID. Поддерживаются `*`, точная версия, `=`, `<`, `<=`, `>`, `>=`, `^`, `~` и пересечение через пробел, например `>=1.2.0 <2.0.0`. |
| `provides`, `requires` | Ресурсы `ModuleCapability` с ID вида `movement.motor.step`, точной версией контракта, областью и ролями реализации или потребления. Области — `session`, `world`, `entity`, `local_view`. Поле `visibility` у поставщика задаёт аудиторию опубликованного состояния (`public`, `owner`, `authority`, `local`). |
| `roles`, `factories`, `presentation` | Объявите роли и сопоставьте роли упорядоченный массив путей. Роли — `offline_authority`, `server`, `predicting_owner`, `observer`, `local_presentation`. Дополнительные fragments из `presentation` попадают только в последнюю роль. |
| `attach`, `phases`, `reads`, `writes`, `order` | ID применимых архетипов, фаз и полей, затем ID модулей-предшественников. Зависимость включает модуль. Запись в `order` определяет порядок уже включённых модулей. Для поля в одной роли и фазе допустим один писатель. |
| `actions` | Ресурсы `ActionSchema`. Например, `movement_walk`, вид `axis`, контекст `actor`, привязки `["W", "S"]`. Другие виды — `held`, `edge`. |
| `save` | Ресурс `SaveSchema` с областью `world`, `sector`, `entity` или `player_identity`, стабильным `component_key` и положительным `field_version`. Пустое поле объявляет отсутствие записи. |
| `simulation`, `wire_schemas` | Для каждой предоставленной capability укажите `Input`, `Contact`, `Scripted`, `Commit`, `Observed`, `local_only` или `transient`. Словарь wire-схем сопоставляет смысловому ID положительную версию схемы. |
| `authoring` | Словарь категорий `component_keys`, `shapes`, `sockets`, `required_refs`, `spawn_archetypes` с массивами имён. |

В этом примере скорость влияет на симуляцию, а покачивание камеры задаёт локальное представление.

```gdscript
@tool
class_name MotorSettings
extends ModuleSettings

@export var speed_mps := 4.0
@export var camera_bob := true
```

В манифесте укажите `settings_schema = {"speed_mps": "simulation", "camera_bob": "presentation"}`. Полный пример с ролями, действием и сетевой схемой находится в [тестовом манифесте motor](../tests/profile/fixtures/modules/movement/motor/manifest.tres).

## GameProfile

| Поля | Что задать |
|---|---|
| `id`, `version`, `base_profile` | Имя профиля в snake_case, версию SemVer и необязательную ссылку на базовый GameProfile. |
| `modules` | Для каждой записи `ModuleEntry` задайте `module_id`, `version_constraint`, `enabled` и словарь `settings_patch`. Умолчания типа → patch базового профиля → patch дочернего. Каждая запись слоя заменяет флаг и ограничение версии, а ключи patch объединяются. Явное выключение обязательной зависимости даёт ошибку. |
| `providers` | При нескольких кандидатах добавьте `ProviderChoice` с областью, ID capability и ID включённого модуля. Потребитель получает поставщика нужной версии в каждой своей роли. |
| `archetypes` | Записи с `archetype_id`, необязательным `base_id`, ID модулей-fragments и локальными скалярными настройками. Компилятор проверяет ссылки и циклы. |
| `actions` | Записи `ActionOverride` с ID, контекстом и новыми привязками включённого действия. Вид задаёт манифест. |
| `world_defaults`, `collision_rules`, `content_revision` | Имена исходного мира, входа и политики резидентности (`world_definition_id`, `entry_id`, `residency_policy_id`), именованные правила коллизий и ревизия контента. |
| `online_policy` | `required_modes` принимает `offline`, `listen`, `dedicated`. `admitted_authority_only_capabilities` перечисляет разрешённые capability класса Commit/Observed. Пустая ссылка наследует политику родителя. |
| `module_roots` | Дополнительные каталоги `res://` для самодостаточного профиля. Тестовые профили используют их для своих fixtures. |

В качестве примеров откройте [corridor_horror_stub](../tests/profile/fixtures/corridor_horror_stub.tres) и [open_world_stub](../tests/profile/fixtures/open_world_stub.tres). Коридорный профиль задаёт скорость поверх общей базы и выбирает сетку инвентаря для safe room. Открытый мир включает плавание, торговлю и другой складской сервис.

Проект хранит UID `demo_full.tres` в `framework/default_profile`. Пока этот профиль пуст. Lobby и Laboratory получают его digest при сетевом допуске и продолжают использовать свои сцены, переходы и сохранения.

## Запуск статического мира

`--game-profile` принимает путь `res://`, UID или ID ресурса. Для ID задайте каталоги в `framework/profile_roots` (по умолчанию `res://addons/daedalion/demo/profiles`). Каталог M1 распознаёт тип ресурса по зависимостям. Boot ищет определение мира в этих каталогах и рядом с выбранным профилем. Повторяющийся ID требует устранить неоднозначность.

`WorldDefinition` задаёт `id`, `profile_id`, непустую `content_revision`, сцену `placements` с корнем `WorldContext` и словарь `entries`. Значение входа — относительный путь к размещению или маркеру `Node3D`. Профиль и определение должны совпадать по ID профиля и ревизии контента. В M2 поле `world_overrides` зарезервировано: непустое значение вызывает ошибку. Размещения содержат общую симуляцию. HUD и камеры модулей размещайте в фабриках `local_presentation`.

Boot разрешает базу и слои выбранного профиля. `--world-definition` и `--entry` переопределяют `world_defaults`. Выбор другого определения входит в digest, а точка входа текущего запуска выбирает `world.entry_point`. После проверки сетевых ролей boot создаёт сессию, мир, размещения и привязывает вход. Только затем онлайн-режим открывает транспорт. Ошибка CLI, профиля, мира, входа или транспорта завершает процесс с кодом 1. `--world` зарезервирован для имени сохранённого прохождения. В M2 загрузчик статического мира не открывает хранилище прохождений.

| Запуск | Сборка сессии | Представление | Допуск |
|---|---|---|---|
| Solo, по умолчанию | `offline_authority` | Фабрики `local_presentation`, контейнер мира и камера | Транспорт отсутствует |
| `--game-host` | `listen`, фабрики `server` | Как в solo | Серверный endpoint |
| `--game-server` | `server`, фабрики `server` | Обновление SubViewport отключено | Серверный endpoint |

Для отдельного dedicated-процесса в переходном проекте используйте `--script res://addons/daedalion/core/boot/dedicated_server_boot.gd`. Этот SceneTree оставляет только autoload `Framework` до создания узлов Godot. Так в процессе отсутствует и глобальный InputHelper проекта 1.x. Обычная смена сцены в уже запущенном проекте сохраняет его autoload. Примеры команд приведены в [testing.md](testing.md).

Для listen и dedicated `ProfileOnline.issues(resolved)` проверяет объявления и фабрики по области и роли. Input и Contact требуют реализаций `server` и `predicting_owner`. Например, пропуск owner у motor даёт `movement.motor/movement.motor.step/predicting_owner`. Для Scripted требуется серверная реализация. Commit и Observed допускают authority-only при наличии серверной реализации и ID capability в `online_policy.admitted_authority_only_capabilities`. Одной записи в разрешающем списке для Input недостаточно. Диагностика перечисляет все пропуски.

У каждой онлайн-сессии статического мира свой `SceneMultiplayer` и дочерний `Control` с общим обработчиком hello. При расхождении digest сервер отправляет отсортированный список модулей симуляции с версиями и хешами simulation-настроек. Клиент пишет причину и первые различия в журнал. Формат и границы описаны в [networking.md](networking.md#profile-admission).

## Контексты и роли

`Framework.start_session(profile_or_resolved, role, diagnostics)` принимает `GameProfile` или `ResolvedProfile`. При ошибке он возвращает `null` и добавляет причины в переданный `Array[ProfileDiagnostic]`. Сессия фиксирует собственную копию разрешённого профиля. Свойство `session.profile` выдаёт снимок для чтения. Первую живую сессию возвращает `Framework.session()`.

| Роль сессии | Роли фабрик |
|---|---|
| `offline_authority` | `offline_authority` и `local_presentation` |
| `server` | `server` |
| `listen` | `server` и `local_presentation` |
| `client` | Сервисы могут иметь реализации `predicting_owner`, `observer`, `local_presentation`. У сущности поле `client_role` выбирает ровно одну сетевую роль. Локальное представление доступно обеим. |

`session.create_world(scene, diagnostics)` ожидает сцену с корнем `WorldContext`. Без сцены он создаёт пустой мир. Каждый мир владеет своим `World3D`, часами и индексом сущностей. Узлы `EntityContext` в сцене задают `archetype_id`, неизменяемые после сборки `placement_key` и `local_id`. Пара ключей даёт ID `a:` с JSON-массивом двух строк. Имена и пути узлов можно менять. `world.spawn(archetype_id)` выделяет ID `r:1`, `r:2` и далее. `world.high_water_mark` хранит последний выделенный номер в памяти. Теги `membership`, например `interaction_target`, индексируются при сборке. `world.members(tag)` возвращает выборку этого мира.

Фабрика — путь или UID сцены `PackedScene` либо скрипта узла с конструктором без аргументов. Область определяется по `provides` для роли. По умолчанию фабрика без предоставляемого контракта относится к `entity`. Для нескольких областей укажите `factory_scopes` вида `{путь: область}`. Фабрики `session` и `world` создаются на соответствующий контекст. Сервисы публикуются по выбранному поставщику, роли и capability. Первый корень фабрики поставщика в этой области и роли служит адресатом запросов. Порядок путей внутри манифеста значим. Фабрики `entity` и `local_view` входят в план выбранного архетипа с унаследованными fragments и настройками. Поле манифеста `attach` ограничивает допустимые архетипы, включая потомков указанного базового архетипа.

Перед `add_child` всех корней одной области контекст публикует ссылки и вызывает у корня необязательный метод `bind_context(context, execution_role)`. Потребитель объявляет `requires` и сохраняет ссылку нужного типа. В примере модуль получил мировой журнал и записывает в него подтверждённый тик.

```gdscript
class_name JournalFragment
extends Node

var ledger: StubWorldLedger

func bind_context(entity: EntityContext, role: String) -> void:
    ledger = entity.world.service("inventory.stock.entries", role) as StubWorldLedger

func tick_commit(tick: int, _delta: float) -> void:
    ledger.events.append(str(tick))
```

Сервис сессии доступна через `entity.session.service(id, role)`. Для сигналов о совершившемся изменении используйте типизированный сигнал сервиса и подписчика в дереве модуля. Узлы `Timer` размещайте в поддереве модуля.

## Тик и остановка

`GameProfile.ticks_per_second` задаёт фиксированную частоту для всех миров сессии. Ноль наследует значение базового профиля, корневое умолчание равно 60 Гц. Частота, отличная от 60 Гц, входит в `simulation_digest`. При 60 Гц профиль сохраняет прежний digest. Мир накапливает физическое время и за каждый полный интервал исполняет один `clock.step()`. Для ручного шага в тесте вызовите `world.set_physics_process(false)`.

Фазы идут в порядке `input → probes → mode → integrate → contacts → commit → present`. Для каждой фазы компилятор учитывает `depends` и `order`. Внутри одной роли и фазы он также ставит писателя перед читателем поля и выбранного поставщика capability перед потребителем. Среди готовых модулей берётся наименьший ID. Цикл даёт диагностический путь. При сборке корни мировых сервисов и fragments связывают методы `tick_<фаза>(tick: int, delta: float)` для объявленных фаз. В пределах одного модуля сохраняется порядок регистрации экземпляров. Во время тика используются массивы `Callable` и заранее полученные ссылки. Поиск `Framework.world_of(node)` по предкам предназначен для сборки и инструментов.

`Framework.stop_session(session)` освобождает поддерево синхронно вне тика. Во время ручного `clock.step()` или физической обработки сессии Framework снимает её с регистрации и вызывает `queue_free()`. Текущие обработчики завершаются с живыми ссылками. Выход корня фабрики из дерева снимает его обработчики.

Boot передаёт `display=true` в `create_world(scene, diagnostics, display)`. В solo и listen мир сразу входит в растягиваемый `SubViewportContainer` этой сессии. Активная камера рендерит в SubViewport и использует его собственный World3D. Если профиль не создал камеру, boot помещает её в выбранную точку входа. Программный вызов по умолчанию строит мир для симуляции без контейнера.

`session.census(module_id)`, `world.census(module_id)` и `entity.census(module_id)` измеряют живые экземпляры в соответствующем поддереве. Доступны `services`, `fragments`, `handlers[phase]`, `timers` и `subscriptions`. Подписка учитывается у узла-получателя. Получатель служебного `tree_exiting` — `ContextAssembly`, поэтому это соединение не увеличивает счётчик модуля. Фильтр также исключает служебные C++-обработчики движка, например обновление MeshInstance3D при изменении mesh. Вызов без ID суммирует модули. Пример сборки с двумя размещениями находится в [статическом мире тестов](../tests/world/fixtures/static_world.tscn).

## Разрешение и проверка

1. Выберите GameProfile в FileSystem редактора. Inspector покажет включённые модули, причины включения, настройки, поставщиков по ролям и диагностику. Кнопка **Resolve profile** пересобирает результат после изменения вложенного ресурса.
2. Запустите `tools/check.sh profiles` для проверки всех ресурсов GameProfile. Намеренно ошибочные fixtures перечислены с ожидаемыми кодами в [expected_errors.json](../tests/profile/fixtures/expected_errors.json). Новый ошибочный профиль завершает команду с ошибкой.
3. В коде вызовите `Framework.compile(profile)` для отдельной сборки или `Framework.resolved_profile()` для ленивого чтения `framework/default_profile`. Проверяйте `result.is_valid()` перед использованием результата. Каждая `ProfileDiagnostic` содержит severity, code, profile, module, field и сообщение с исправлением.

Компилятор объединяет слои от корня к потомку, замыкает зависимости и обходит граф зависимостей и порядка в отсортированном порядке ID. Затем он проверяет контракты, собирает списки фабрик и строит расписание по ролям и фазам. В сетевом режиме Input/Contact требует объявления и фабрики для server и predicting_owner на каждой такой capability. Для предварительной проверки явной роли доступен `ProfileCompiler.compile(profile, "server")`.

`simulation_digest` — SHA-256 от канонического JSON с сортировкой ключей и полной точностью чисел. В него входят ID и версии модулей симуляции, их настройки с пометкой simulation, ID и виды действий с контекстом, save/wire схемы с версиями, сетевые контракты и выбранные поставщики, архетипы, правила коллизий, исходные параметры мира и ревизия контента. Бинды, параметры presentation, пути фабрик и имена профилей остаются вне digest. У ошибочной сборки digest пуст.
