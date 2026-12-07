# 困困云项目约定

- 产品负责人明确批准的事项和当前任务指令优先，其次是 Phase 0 已确认的需求与内部接口。对冲突记录双方来源、原文差异、影响和选项。建议、候选方案及 PENDING 需另行确认。
- 核心需求包括当地时间作息、跨午夜、本地保存、默认限制全部 iOS 允许限制的 App、困困云 Shield、五分钟临时放行及到期恢复、起床解除和权限撤销。界面无 App 选择器及用户白名单。
- 保持设备与作息解耦。真实通信方案及指标待硬件队友确认。Mock 数据必须标识并与实体设备数据独立缓存。睡眠算法由硬件团队负责。
- Swift 核心层只依赖标准库和 Foundation。原生 Screen Time、Xcode、签名、系统回调和跨进程存储由 CP01-B 负责。正式 SwiftUI 与 Figma 设计接入由 CP02 负责。
- 记录实际验证状态 `NOT_RUN / BLOCKED / PASS / FAIL`。Windows 静态检查、SwiftPM 本地测试、iOS 编译、真机与硬件联调分别记录。
- 延续当前授权边界，未经明确授权不提交、推送、改写历史或变更远程与账户配置。
- 所有项目交付物优先保存在 E 盘项目目录。
- 截图、录屏、日志和测试附件统一放入 `artifacts/`。
- 项目专用临时文件优先使用 `artifacts/tmp/`。
- 不主动在 C 盘创建项目产物目录。
- 工具强制使用系统临时目录时，最终交付物必须归档至项目目录。
- 不修改系统级 TEMP/TMP 环境变量。
- 最终报告提供 E 盘实际文件路径。

[产品基线](docs/phase-0/01-product-baseline.md) · [架构及风险](docs/phase-0/02-technical-architecture.md) · [接口契约](docs/phase-0/03-interface-contract.md) · [开发路线](docs/phase-0/04-development-roadmap.md) · [验收矩阵](docs/phase-0/05-acceptance-matrix.md)
