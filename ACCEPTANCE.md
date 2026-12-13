# 状态协调循环验收用例

状态为**待实现、未执行**。测试记录以 `K0984` 为前缀。

| 编号 | 准备和操作 | 预期结果 |
| --- | --- | --- |
| 01 | 为状态协调循环构造最小有效资源声明及服务快照，调用 reconcile。对照组覆盖首次创建和相同声明再次执行。分别保存输入和输出 | 检查变更集与状态的可观察结果。对照服务模拟器检查资源状态收敛、超时与清理 |
| 02 | 给 `reconcile` 传入超出声明范围的资源声明及服务快照，检查 `controller_diagnostic` | 服务拒绝时不伪造成功状态 |
| 03 | 在独立上下文中重放 01，交错执行一次失败路径 | 两份输入互不污染，成功样本仍符合 01，未遗留资源 |
| 04 | 验证 `WorkQueue` 去重、处理中标脏重排、指数退避与 `finalizer_plan`，以及 `objectset_hash`、`objectset_owned`、`objectset_plan` 多对象创建、更新、剪枝与 `prune=false`/外部对象隔离 | 与上游 `lasso` 及 `wrangler/v3` 规则一致；删除回调失败不移除 Finalizer，非归属或 `prune=false` 对象绝不被删 |
| 05 | 验证 `feature_gates_apply` 开关解析、原子回滚与 `locked` 锁定保护，以及 `psa_admit` 对 `privileged`/`baseline`/`restricted` 的准入拦截 | 锁定开关不可改写，失败保持原表不变；`restricted`/`baseline` 阻断特权与逃逸配置 |

验收依据为「对照服务模拟器检查资源状态收敛、超时与清理」。需保存实际输入、预期结果和可重复的运行命令。仅提交文档不能视为验收通过。
