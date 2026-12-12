# 有限域契约验证

- 实现提交 `36e607146953aa15edc33c3352d10726d03ef67a`，工具 `k v0.4.1-65-gaa152f5 (runtime ad0b647c1a57)`
- [端到端程序](../tests/e2e.k) 通过。验证范围为对 helm.cattle.io/v1 HelmChart 的 spec.chart 做单次协调。调用方提供已确认的快照与已连接套接字。缺失时创建，相同目标不写，修改携带 UID 与资源版本。仅在应答身份、版本和目标均匹配时发布新状态。每次调用接管连接，超时或冲突后须重新读取服务端状态。仅 HTTP/1.1 定长应答，未含 TLS、鉴权、自动重试、安装结果或其他字段协调。
- [独立判据及枚举](model.k) 生成 192 个观察值，期望为真的有 10 个，为假的有 182 个。
- 输入边界为六种响应状态、初始有无对象、两类 UID、版本、来源及命名空间，核对确认结果和失败保留。另以回环验证 POST、无写入、PATCH、409、超时和连接回收。未操作真实集群。
- 契约文件 SHA-256 为 `da2364ad608bd7ef8c1a63aed8be27e6c3347aba68213ea721dd227fa957e6ad`。

## 结果

```text
states: 383 generated, 192 distinct, 0 left on queue, depth 2
actions (times enabled): Done=191 Evaluate=191
VERDICT: PASS
states: 385 generated, 193 distinct, 0 left on queue, depth 2
actions (times enabled): Done=192 Evaluate=192
VERDICT: PASS
```

TLC 穷举前 N−1 和全部 N 个观察值。每个编号由 K 测试程序的循环确定。每行包含编号、独立预期、实际判定与后置条件。模型校验判定相符且后置条件成立。检查对象是实际 K 代码在有限域内的结果表，不覆盖未枚举输入、真实并发交错、编译器正确性或外部服务行为。

## 反例

在临时副本把 `state.uid[..] != uid` 改为 `state.uid[..] == uid` 后，第 20 号观察值出现反例。预期 1，实际 0，后置条件 0。模型中反转 Observed 判断也触发 ContractHolds 违规。原始源码未被更改。

## 复核

运行 `k run tests/e2e.k` 和 `k run verification/model.k`。正式复核使用 kense 主仓库的 [验证脚本](https://github.com/kense-labs/kense/blob/main/ecosystem/verify.py) 和 dmoka/skills 的 model-check-design 工具。
