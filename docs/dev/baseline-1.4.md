# Daedalion 1.4.0 · исходная композиция M0

Снимок `495707f9`, Godot `4.7.2.stable.arch_linux.ed1daf0bf`, Linux, headless, чистый `XDG_DATA_HOME`. Offline runner использует `--fixed-fps 60`. Laboratory dedicated запускается существующим process fixture с одним admitted клиентом через файловый транспорт, без маршрута движения. Снимок снимается после 120 физических кадров от добавления сцены или от готовности серверной комнаты с клиентом.

`tools/check.sh census` записывает JSON в `reports/census/`. Повторный запуск в этой среде даёт побайтово одинаковые JSON. Счётчики относятся к указанным версии движка, сценам и ролям. В частности, внутренние узлы UI, состояние таймеров, флаги обработки и связи после физического прогрева зависят от движка, режима запуска и окружения. Сравнивать их следует при тех же настройках. В JSON нет времени выполнения, расхода памяти и сетевого трафика.

## Узлы и обработчики

M1 добавляет во всех шести конфигурациях один autoload-узел `Framework` с нулём callbacks и связей. Все остальные поля census совпадают с исходными.

В узлах сцены учтены внутренние дети Godot. Колонки callbacks показывают, на скольких узлах включён соответствующий флаг `is_processing_*` или `is_processing`. Родительский `process_mode` и пауза дерева могут при этом препятствовать доставке callback. Связи суммируются по исходящим сигналам через `get_signal_connection_list()`. Из суммы исключены временные нативные подписки Area3D на вход и выход из дерева перекрывающихся тел и зон. Например, сырой итог dedicated Laboratory менялся между 9890 и 9896 в двух одинаково настроенных запусках. Счётчики таблицы используют одинаковое правило во всех ролях.

| Сцена | Узлы сцены | Поддерево игрока | Поддеревья autoload | `_process` | `_physics_process` | `_input` | `_unhandled_input` | `_shortcut_input` | Связи |
|---|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| Полный игрок, пустой мир | 664 | 663 | 20 | 13 | 8 | 1 | 4 | 0 | 3460 |
| Lobby | 3660 | 681 | 23 | 79 | 121 | 56 | 16 | 11 | 5091 |
| Laboratory | 6080 | 663 | 20 | 32 | 124 | 26 | 4 | 0 | 4236 |
| MainMenu | 486 | — | 20 | 23 | 0 | 58 | 19 | 5 | 2769 |
| Laboratory dedicated, один клиент | 5426 | 149 | 43 | 21 | 121 | 25 | 0 | 0 | 9214 |

JSON раскрывает до 30 путей скриптов и 20 нативных классов в каждом срезе, распределения обработчиков по путям скриптов и количество членств в группах. Срезы включают каждого игрока и его прямых детей, каждого NPC, интерактивные объекты по классу скрипта, корни UI/HUD и autoload. В Lobby 10 классов интерактивных объектов, в обеих ролях Laboratory по 10 классов и два NPC. Срезы могут пересекаться. Поддеревья autoload считаются без измеряемой комнаты. Идентификаторы экземпляров во внутренних группах Godot, автоматические имена и имена аватаров нормализуются.

## Физика и таймеры

Физические показатели получены обходом дерева. В PhysicsServer3D нет публичного списка RID. В таблицу входят тела, области и `CollisionShape3D`, включая выключенные узлы. Формы и тела, созданные только в сервере физики, а также формы внутри CSG или GridMap, могут не иметь отдельного узла в дереве. В парных колонках показаны общее число и число включённых, запущенных или мониторящих.

| Сцена | Таймеры | RayCast3D | ShapeCast3D | Area3D | Character / Animatable / Rigid / Static | CollisionShape3D |
|---|---:|---:|---:|---:|---:|---:|
| Полный игрок | 37 / 1 | 1 / 1 | 5 / 4 | 1 / 1 | 1 / 0 / 0 / 0 | 4 |
| Lobby | 67 / 3 | 2 / 2 | 5 / 4 | 48 / 46 | 1 / 47 / 57 / 294 | 579 |
| Laboratory | 267 / 45 | 1 / 1 | 5 / 4 | 33 / 30 | 3 / 23 / 66 / 1218 | 1429 |
| MainMenu | 11 / 0 | 0 / 0 | 0 / 0 | 0 / 0 | 0 / 0 / 0 / 0 | 0 |
| Laboratory dedicated | 239 / 37 | 1 / 0 | 5 / 4 | 34 / 31 | 3 / 23 / 66 / 1218 | 1430 |

## Сохранение и сеть

Участников обнаруживает тот же набор групп и методов, что и путь сохранения 1.x. Число записей берётся из массива каждого вида в результате `CogitoSceneManager._scene_persistence.capture(level)`. Снимок остаётся в памяти и не публикуется в слот. В таблицу не входят манифест авторских ID, отдельное сохранение игрока и остальные записи сетевого формата мира.

| Сцена | `Persist` | Метод `save` | `Persist` и `save` | `save_object_state` и `save` | Узлы / состояния / атрибуты / элементы / удаления | Записей |
|---|---:|---:|---:|---:|---:|---:|
| Полный игрок | 0 | 2 | 0 | 0 | 0 / 0 / 0 / 0 / 0 | 0 |
| Lobby | 37 | 125 | 37 | 79 | 37 / 79 / 0 / 7 / 0 | 123 |
| Laboratory | 90 | 105 | 72 | 25 | 72 / 25 / 17 / 82 / 0 | 196 |
| MainMenu | 0 | 0 | 0 | 0 | 0 / 0 / 0 / 0 / 0 | 0 |
| Laboratory dedicated | 90 | 105 | 72 | 25 | 72 / 25 / 17 / 82 / 0 | 196 |

| Laboratory dedicated | Значение |
|---|---:|
| Методы RPC на живых узлах сессии, 18 путей скриптов | 58 |
| Объекты в `net_entities.objects` / аватары / полёты | 121 / 1 / 0 |
| Декларации `net_sim_registry`, всего | 1657 |
| Input / Contact / Scripted / Commit / Observed | 3 / 36 / 1294 / 320 / 4 |
| Именованные `NetSimProfile.WIRE_IDS` | 8 |

RPC считаются по объединению `Script.get_rpc_config()` и `Node.get_node_rpc_config()` для каждого экземпляра. RPC и сетевые реестры опрашиваются только при запущенной сессии. В числе wire IDs пропущен пустой зарезервированный индекс 0.

## Минимальная offline-композиция

[`tests/player/minimal_player.tscn`](../../tests/player/minimal_player.tscn) инстанцирует тот же prefab под пустым `Node3D`. Родитель удаляет проверенные ветви до входа игрока в дерево. Контроллер сохраняет оригинальный скрипт. Удалены автоподбор, два автопотребителя и их атрибуты health/stamina, strength, sanity, oxygen, светомер, тестовая валюта, обе ветви элементов, проигрыватель шагов, подводный визуальный эффект, третьеличный rig с его AnimationTree и AnimationPlayer. В движении и при сохранении остаются отдельный first-person AnimationPlayer, обе формы стойки, probes, StateChart, PIC и HUD.

| Срез | Узлы сцены / игрока | `_process` / `_physics_process` | `_input` / `_unhandled_input` / `_shortcut_input` | Таймеры | Area3D | CollisionShape3D | Связи | Записи сцены |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| Полный игрок | 664 / 663 | 13 / 8 | 1 / 4 / 0 | 37 / 1 | 1 / 1 | 4 | 3460 | 0 |
| Минимальный игрок | 532 / 531 | 10 / 6 | 1 / 4 / 0 | 23 / 1 | 0 / 0 | 2 | 2844 | 0 |

В обеих конфигурациях одно тело CharacterBody3D, один включённый RayCast3D и четыре включённых ShapeCast3D из пяти. Вариант измерен offline. При создании сетевой реплики `net_avatar.gd:138` обращается к `Rig/Skeleton3D`, поэтому её минимальная композиция потребует отдельного решения.

## Hard dependencies found by removal

Каждая проба удаляла ветвь из отделённого инстанса полного prefab, затем запускала актёра в пустой сцене на 120 физических кадров. Проверялись старт, сохранение и восстановление состояния игрока в памяти, построение checkpoint и профиля движения в специальных пробах, открытие инвентаря, проверка головы в воде и звук приземления. Для drop и carry marker дополнительно вызывался соответствующий вход. Контрольный полный prefab проходил эти действия. Ниже приведены первичные ошибки и места, где удалённый узел разыменовывается или ожидается при поиске.

| Удалённая ветвь | Наблюдаемый результат | Жёсткая зависимость |
|---|---|---|
| `StandingCollisionShape` | `Node not found: "StandingCollisionShape"`. В `_ready` чтение `shape` из `null instance`. Сохранение и восстановление обращаются к `disabled`. | `addons/cogito/CogitoObjects/cogito_player_advanced.gd:317`, `:397`, `addons/cogito/SceneManagement/cogito_player_advanced_state.gd:182`, `:188` |
| `CrouchingCollisionShape` | `Node not found: "CrouchingCollisionShape"`. `Invalid access to property or key 'shape' on a base object of type 'null instance'.` Снимок стойки также обращается к отсутствующему узлу. | `addons/cogito/CogitoObjects/cogito_player_advanced.gd:318`, `:405`, `addons/cogito/SceneManagement/cogito_player_advanced_state.gd:183`, `:189` |
| `CrouchShapeCast` | `Node not found: "CrouchShapeCast"`, затем `Cannot call method 'add_exception' on a null value.` В стоячем состоянии ломается и `is_colliding()`. | `addons/cogito/CogitoObjects/cogito_player_advanced.gd:315`, `:425`, `:2700` |
| `SwimmingHeadShapeCast` | `Node not found: "Body/Neck/Head/Eyes/Camera/SwimmingHeadShapeCast"`. `Cannot call method 'force_shapecast_update' on a null value.` Позиция cast требуется в стойке, save и load. | `addons/cogito/CogitoObjects/cogito_player_advanced.gd:309`, `:2457`, `:2710`, `addons/cogito/SceneManagement/cogito_player_advanced_state.gd:97`, `:127` |
| `LedgeClimbingShapeCast` | `Cannot call method 'add_exception' on a previously freed instance.` Экспортированный узел нужен уже в `_ready`. | `addons/cogito/CogitoObjects/cogito_player_advanced.gd:413` |
| `Wieldables` | `Node not found: "%Wieldables"`. При восстановлении `Cannot call method 'get_children' on a previously freed instance.` | `addons/cogito/CogitoObjects/cogito_player_advanced.gd:337`, `addons/cogito/Components/PlayerInteraction/WieldableHandler.gd:154` |
| `InventoryInterface/QuickSlots` | `Node not found: "QuickSlots"`, затем `Cannot call method 'show' on a null value.` при привязке инвентаря. Сетевой код также читает размер bar напрямую. | `addons/cogito/InventoryPD/UiScenes/inventory_interface.gd:34`, `:318`, `addons/cogito/Networking/net_avatar.gd:99` |
| `Player_HUD` | Старт и захват состояния завершаются. При команде Inventory движок сообщает `handle_crash: Program crashed with signal 11`. GDScript backtrace указывает на вызов через экспортированный HUD. | `addons/cogito/PackedScenes/cogito_player_advanced.tscn:17757`, `addons/cogito/CogitoObjects/cogito_player_advanced.gd:1310` |
| `GUI` или только `StateChartDebugger` | `Node not found: "GUI/Panel/AspectRatioContainer/StateChartDebugger"`, затем `Invalid assignment of property or key 'enabled' with value of type 'bool' on a base object of type 'null instance'.` Инициализация local input обрывается. | `addons/cogito/CogitoObjects/cogito_player_advanced.gd:382`, `:1232` |
| `NavigationAgent3D` | `Node not found: "NavigationAgent3D"` при инициализации, даже в пустом мире. | `addons/cogito/CogitoObjects/cogito_player_advanced.gd:327` |
| `HealthAttribute` или `StaminaAttribute` по одному | `Invalid access to property or key 'health'` или `'stamina' on a base object of type 'Dictionary'.` Удаление вместе с соответствующим AutoConsume проходит проверку. | `addons/cogito/Components/AutoConsumes/auto_consume.gd:50` |
| `SlidingTimer` | `Node not found: "SlidingTimer"`, затем `Cannot call method 'stop' on a null value.` при входе в стоячую стойку. | `addons/cogito/CogitoObjects/cogito_player_advanced.gd:320`, `:2681` |
| `JumpCooldownTimer` | `Node not found: "JumpCooldownTimer"`. Построение checkpoint и профиля читает `time_left` и `wait_time` из `null instance`. | `addons/cogito/CogitoObjects/cogito_player_advanced.gd:321`, `:578`, `:693` |
| `Rig` отдельно | `Invalid assignment of property or key 'rotation' with value of type 'Vector3' on a base object of type 'previously freed'.` Совместное удаление третьеличной ветви проходит offline. | `addons/cogito/Scripts/player_animation_tree.gd:30` |
| `ItemDropShapeCast` | `Invalid access to property or key 'target_position' on a base object of type 'previously freed'.` Ошибка при drop. | `addons/cogito/CogitoObjects/cogito_player.gd:335` |
| `CarryablePosition` | `PIC: Error, no carryable position reference set!` при вычислении цели переноса. Текущий код возвращает позицию PIC как fallback. | `addons/cogito/Components/PlayerInteraction/CarryHandler.gd:27` |
| `InteractionRaycast` | `Node not found: "Body/Neck/Head/Eyes/Camera/InteractionRaycast"`, затем `Cannot call method 'add_exception_rid' on a null value.` | `addons/cogito/CogitoObjects/cogito_player_advanced.gd:389`, `addons/cogito/Components/PlayerInteractionComponent.gd:159` |
| `PlayerInteractionComponent` | `Node not found: "PlayerInteractionComponent"`. Затем ошибки присваивания `interaction_raycast`, подписки HUD и вызова `save()`. | `addons/cogito/CogitoObjects/cogito_player.gd:95`, `addons/cogito/CogitoObjects/cogito_player_advanced.gd:389`, `addons/cogito/Scripts/player_hud_manager.gd:121`, `addons/cogito/SceneManagement/cogito_player_state.gd:118` |
| `LightMeterAttribute`, `FootstepPlayer` по одному | Ошибок в пробе нет. Локальный детектор шагов допускает отсутствие, включая обработчик приземления. Сетевой код проверяет наличие светомера перед созданием fallback visibility. | `addons/cogito/CogitoObjects/cogito_player_advanced.gd:324`, `:1668`, `addons/cogito/Networking/net_avatar.gd:105` |

A2/A4 [плана](modularity-plan.md) уже описывают сцепление формы, probes, StateChart и save с контроллером, цикл PIC ↔ HUD и связь quickslots с сетевым аватаром. Пробы добавляют воспроизведённые точки раннего отказа в offline, обязательный путь к отладчику даже при выключенной настройке, падение при вызове через удалённый HUD, зависимость AutoConsume от отсутствующего ключа атрибута, пару Rig ↔ AnimationTree, обязательный lookup NavigationAgent3D и отдельные точки отказа drop/carry. Удаление шагов, светомера и визуального эффекта воды в offline подтверждено исполнением. Эти границы служат входом для M3–M5, а случаи инвентаря, survival и HUD также относятся к стадиям их модулей.

## NS9 release gate (host, 2026-12-03)

Maintainer PC (Ryzen 7 5800X3D class, 16 threads), real ENet, commit 793c31e9 (1.4.0 code + lint cleanup). Full gate `tools/release_gate.py --jobs 2 --cpu-cap 12` (report `reports/ns9-baseline-2.0.{json,md}`, not committed): matrix, workloads, offline, unit and the 20-minute soak pass (121 reconnect cycles, memory growth 0.5 MiB of the 8 MiB limit, no unplanned suspensions). Seven behavior cells failed at `--jobs 2`: six `replay_budget` suspensions at 150 ms (five of them failed the same way on 2026-12-02 before the release) and one flick cell at 16 ms. The behavior part rerun alone at `--jobs 1 --rtts 16 150` (`reports/ns9-baseline-2.0-beh-j1.json`) passed all 38 cells, so these were load effects. Flick owner barrel step is 24.63 cm against the 25 cm limit (margin 0.37 cm): watch it when motor code moves (M3).

Dedicated server tick, 16 ms RTT, 60 s steady window, µs (p50 / p95 / p99 / max), server downstream per client:

| Scene, players | p50 | p95 | p99 | max | Down B/s per client |
|---|---:|---:|---:|---:|---:|
| Lobby, 1 | 2888 | 3474 | 3850 | 6405 | 26 212 |
| Lobby, 2 | 3401 | 4336 | 4877 | 7783 | 35 031 |
| Lobby, 4 | 4027 | 5160 | 5804 | 10155 | 52 623 |
| Lobby, 8 | 5806 | 7370 | 8104 | 12704 | 87 824 |
| Laboratory, 1 | 3119 | 4181 | 5443 | 9298 | 31 602 |
| Laboratory, 2 | 3645 | 4439 | 4941 | 9795 | 40 461 |
| Laboratory, 4 | 5535 | 7231 | 8296 | 15262 | 58 166 |
| Laboratory, 8 | 7332 | 9692 | 10714 | 17503 | 93 798 |

Upstream per client is ~8.9 KB/s in every cell. Run the gate behavior part with `--jobs 1` on this desktop; `--jobs 2` produces load-driven `replay_budget` failures.
