# 有限域契约验证

- 实现提交 `f9b94a02c52219e163be2e79a076e71f48e3ce8d`，工具 `k v0.4.1-65-gaa152f5 (runtime ad0b647c1a57)`
- [端到端程序](../tests/e2e.k) 通过。验证范围为对 helm.cattle.io/v1 HelmChart 做单次协调，提供面向 lasso 的有界工作队列与 Finalizer 生命周期判定、面向 wrangler/v3 的 ObjectSet SHA-1 归属哈希与多对象增改删计划，并新增面向 k8s.io/kubernetes 的 FeatureGate 开关解析（锁定门控保护与原子应用）与 PodSecurity Admission（privileged/baseline/restricted）准入判定。
- [独立判据及枚举](model.k) 生成 416 个观察值，期望为真的有 171 个，为假的有 245 个。
- 输入边界为保留原 352 项 HelmChart、WorkQueue、Finalizer 与 ObjectSet 判据，新增 32 项 FeatureGate 覆写与锁定保护判据及 32 项 PodSecurity 准入判据，共 416 项。
- 契约文件 SHA-256 为 `b3a94e1d8900e24bab0cc0c44e90af85164587bd6aa1bcdf92d1a3c34f7738b9`。

## 结果

```text
states: 831 generated, 416 distinct, 0 left on queue, depth 2
actions (times enabled): Done=415 Evaluate=415
VERDICT: PASS
states: 833 generated, 417 distinct, 0 left on queue, depth 2
actions (times enabled): Done=416 Evaluate=416
VERDICT: PASS
```

TLC 穷举前 N−1 和全部 N 个观察值。每个编号由 K 测试程序的循环确定。每行包含编号、独立预期、实际判定与后置条件。模型校验判定相符且后置条件成立。检查对象是实际 K 代码在有限域内的结果表，不覆盖未枚举输入、真实并发交错、编译器正确性或外部服务行为。

## 反例

在临时副本把 `            if work[idx].locked && work[idx].enabled != val { return false; }` 改为 `            if false && work[idx].locked && work[idx].enabled != val { return false; }` 后，第 372 号观察值出现反例。预期 0，实际 1，后置条件 1。模型中反转 Observed 判断也触发 ContractHolds 违规。原始源码未被更改。

## 复核

运行 `k run tests/e2e.k` 和 `k run verification/model.k`。正式复核使用 kense 主仓库的 [验证脚本](https://github.com/kense-labs/kense/blob/main/ecosystem/verify.py) 和 dmoka/skills 的 model-check-design 工具。
