# 困困云 · Phase 0 接口契约草案

以下是 App 内部数据与接口，供 Swift 实现和 Mock 联调评审。真实设备的传输、帧格式和字段均为 PENDING。

## 内部服务

| 接口 | 输入、输出与失败 |
| --- | --- |
| SleepScheduleLogic | 输入 `bedtime`、`wakeTime`（当地小时/分钟）、绝对时间与时区。返回当前窗口、下一个边界和输入错误。为测试注入时钟，作息日期与五分钟绝对截止独立计算。 |
| ScreenTimeService | `getAuthorization` / `requestIndividualAuthorization` / `revoke`；`replaceSchedule(schedule)` 返回实际注册状态或失败；`reconcile(reason)` 返回当前限制状态或不可用原因。iOS 适配层的 `requestTemporaryUnlock(scope)` 返回接受并带有效期，或拒绝及原因，作用域 PENDING。 |
| LocalPersistence | `load/saveSchedule`、`load/updateRestrictionSnapshot`、`load/saveLatestReport`。区分缺失、损坏和写入失败。快照包含 schemaVersion、计划版本、活动时段标识、临时放行状态和截止，以单次跨进程事务更新。 |
| DeviceService | `connect(deviceRef?)`、`disconnect()`、`reconnect()`，外加状态/事件流 `observeEvents()`，及 `readLatestReport()`。连接对象 `deviceRef` 为不透明引用，选择机制 PENDING。实现可用主动读取或消费设备推送后的本地缓存，产品层只读归一化结果。 |
| Mock | Fake clock 与 Screen Time 模拟服务演练状态变更。Mock Device 用固定场景模拟连接、断线、重连、有效晨报、无数据与错误。硬件 Mock 可搭配真实 Screen Time，界面及验收记录同时注明两种来源。 |

## App 与硬件的边界

| 方向 | 拟议语义 |
| --- | --- |
| App → 设备的设置或事件 | 确认硬件是否需要作息偏好、晚安事件或其它指令。可讨论 `scheduleChanged`、`goodNightConfirmed` 的语义、确认和重试规则。MVP 连接不依赖这些命令，确认后再加入适配器。若支持有副作用的指令，需约定幂等键和应答。 |
| 设备 → App 状态 | 归一化为未连接、连接中、已连接、已断开或失败。已连接可带不透明设备引用，设备能力由接口对齐后映射。 |
| 设备 → App 监测 | 解析成归一化报告或无数据。可通过事件提示有新报告，由 App 读取。报告在哪里生成、何时就绪和是否能补发均 PENDING。 |
| 硬件错误与断线 | 事件携带归一化错误及可重试信息，例如超时、链路断开、无效数据、暂不可用或未知。无数据和断线是不同状态，重连后保留作息。一次只执行一次连接流程，旧连接的迟到事件用连接代次过滤。 |
| 报告来源 | 信任具体注入的适配器为真实或 Mock，贯穿缓存/状态/展示。真实和 Mock 最近报告分别缓存。切换来源后重新读取，不用 Mock 填补真实缺失指标。 |

## Mock 报告示例

    {
      "source": "mock",
      "reportId": "demo-night-01",
      "status": "available",
      "reportTimeZone": "Asia/Shanghai",
      "fellAsleepAt": "2026-12-05T23:18:00+08:00",
      "wokeUpAt": "2026-12-06T06:42:00+08:00",
      "totalSleepSeconds": 26640,
      "timeline": [{
        "start": "2026-12-05T23:18:00+08:00",
        "end": "2026-12-06T06:42:00+08:00",
        "state": "asleep"
      }],
      "heartRate": { "unit": "bpm", "average": 62 },
      "respiratoryRate": { "unit": "breaths/min", "average": 15 }
    }

上述 JSON 仅为内部 Mock 示例。无数据场景可用 `{ "source": "mock", "status": "noData" }`，真实适配器发生错误时返回错误而非空报告。可选指标可以缺省，展示层按确认能力处理。图表只有在提供有效、有单位的时间点或区间数据时绘制。时间戳含时区偏移，区间端点有序且归属当前报告。拒收损坏或单位不明的数据，已知缺失指标保持缺失，不填零或生成曲线。总睡眠时长与在床时长分离，不自行从起止时间推断总睡眠时长。若硬件确认支持清醒/睡眠区间，按其数据映射，无睡眠阶段推断。

## 硬件队友待确认

CP01-A 更新：硬件团队确认已计划实现睡眠监测。下列指标、传输和报告细节仍待确认。

- **PENDING** 通信方式、连接对象、设备身份/绑定、发现、配对、安全要求、连接角色与断线重连约定。
- **PENDING** App 可发设置/事件，设备确认方式、错误码、超时、补发与幂等。
- **PENDING** 设备状态和监测数据字段、时间戳和时区、单位、采样/上报频率、无效与缺失定义、心率/呼吸和睡眠区间实际能力。
- **PENDING** 报告生成位置、就绪时间、会话 ID/版本、重连后补取、去重策略及真实数据样例。硬件侧提供一份有效夜间数据和一份缺失/无效样例用于联调。
