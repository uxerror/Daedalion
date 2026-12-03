# Модули и профили

Модуль описывает набор возможностей, который автор может включить в игру. Сохраните ресурс `ModuleManifest` в каталоге модуля, например в `addons/daedalion/modules/movement/motor/manifest.tres`. Для собственных каталогов задайте массив путей в Project Settings → Framework → Module Roots. При компиляции каталог сканируется рекурсивно. Манифест ссылается на фабрики путями или UID. Компилятор проверяет их существование и возвращает пути в порядке сборки. Фабрики создаст соответствующий host в M2.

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

Проект хранит UID пустого демонстрационного профиля в `framework/default_profile`. Он сохраняется при перезаписи Project Settings в редакторе. Для варианта мира в M1 можно передать дочерний GameProfile. Применение настроек отдельного placement относится к сборке мира и сущностей.

## Разрешение и проверка

1. Выберите GameProfile в FileSystem редактора. Inspector покажет включённые модули, причины включения, настройки, поставщиков по ролям и диагностику. Кнопка **Resolve profile** пересобирает результат после изменения вложенного ресурса.
2. Запустите `tools/check.sh profiles` для проверки всех ресурсов GameProfile. Намеренно ошибочные fixtures перечислены с ожидаемыми кодами в [expected_errors.json](../tests/profile/fixtures/expected_errors.json). Новый ошибочный профиль завершает команду с ошибкой.
3. В коде вызовите `Framework.compile(profile)` для отдельной сборки или `Framework.resolved_profile()` для ленивого чтения `framework/default_profile`. Проверяйте `result.is_valid()` перед использованием результата. Каждая `ProfileDiagnostic` содержит severity, code, profile, module, field и сообщение с исправлением.

Компилятор объединяет слои от корня к потомку, замыкает зависимости и обходит граф зависимостей и порядка в отсортированном порядке ID. Затем он проверяет контракты и собирает списки фабрик по ролям и модулей по ролям и фазам. В сетевом режиме Input/Contact требует объявления и фабрики для server и predicting_owner на каждой такой capability. Для предварительной проверки явной роли доступен `ProfileCompiler.compile(profile, "server")`.

`simulation_digest` — SHA-256 от канонического JSON с сортировкой ключей и полной точностью чисел. В него входят ID и версии модулей симуляции, их настройки с пометкой simulation, ID и виды действий с контекстом, save/wire схемы с версиями, сетевые контракты и выбранные поставщики, архетипы, правила коллизий, исходные параметры мира и ревизия контента. Бинды, параметры presentation, пути фабрик и имена профилей остаются вне digest. У ошибочной сборки digest пуст.
