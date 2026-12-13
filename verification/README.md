# 有限域契约验证

- 实现提交 `9f99e54011264e4e08bad52d9120a42c1cae313c`，工具 `k v0.4.1-65-gaa152f5 (runtime ad0b647c1a57)`
- [端到端程序](../tests/e2e.k) 通过。验证范围为对 helm.cattle.io/v1 HelmChart 的 spec.chart 做单次协调，并新增面向 lasso 的有界控制器工作队列（去重、处理中标脏重排、指数退避与停机）与 Finalizer 生命周期判定，以及面向 wrangler/v3 的 ObjectSet SHA-1 归属哈希、四项注解全匹配校验、多对象增改删计划（保护 prune=false 与外部对象）和 ConfigMap 清单编解码。未覆盖无界并发队列、任意 CRD 策略合并补丁或跨命名空间 GC 控制器。
- [独立判据及枚举](model.k) 生成 352 个观察值，期望为真的有 146 个，为假的有 206 个。
- 输入边界为保留原 192 项 HelmChart 确认判据，新增 48 项 WorkQueue 判据、16 项 Finalizer 判据、16 项 ObjectSet 哈希与归属判据、64 项多对象计划与剪枝保护组合及 16 项 ConfigMap 清单编解码判据，共 352 项。真实 kube-apiserver 多对象 Apply 与剪枝由主仓库独立联测覆盖。
- 契约文件 SHA-256 为 `bdf37576b9a80222efa936349d7c3f86c7af94980c8ab55b75c00588ff825190`。

## 结果

```text
states: 703 generated, 352 distinct, 0 left on queue, depth 2
actions (times enabled): Done=351 Evaluate=351
VERDICT: PASS
states: 705 generated, 353 distinct, 0 left on queue, depth 2
actions (times enabled): Done=352 Evaluate=352
VERDICT: PASS
```

TLC 穷举前 N−1 和全部 N 个观察值。每个编号由 K 测试程序的循环确定。每行包含编号、独立预期、实际判定与后置条件。模型校验判定相符且后置条件成立。检查对象是实际 K 代码在有限域内的结果表，不覆盖未枚举输入、真实并发交错、编译器正确性或外部服务行为。

## 反例

在临时副本把 `        if objectset_owned(owner, ex) && !ex.prune_false {` 改为 `        if objectset_owned(owner, ex) {` 后，第 302 号观察值出现反例。预期 1，实际 0，后置条件 1。模型中反转 Observed 判断也触发 ContractHolds 违规。原始源码未被更改。

## 复核

运行 `k run tests/e2e.k` 和 `k run verification/model.k`。正式复核使用 kense 主仓库的 [验证脚本](https://github.com/kense-labs/kense/blob/main/ecosystem/verify.py) 和 dmoka/skills 的 model-check-design 工具。
