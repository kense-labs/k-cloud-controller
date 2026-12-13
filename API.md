# 状态协调循环接口草案

建议导入名为 `cloud_controller`。以下为讨论用伪签名，未承诺 K ABI。

```text
reconcile(input, options) -> Result
controller_diagnostic(error) -> Diagnostic
```

| 契约 | 含义 |
| --- | --- |
| 输入 | 资源声明及服务快照，首个夹具使用「为状态协调循环构造最小有效资源声明及服务快照，调用 reconcile。对照组覆盖首次创建和相同声明再次执行」 |
| 成功 | 返回变更集与状态，可按[验收用例](ACCEPTANCE.md)复核 |
| 失败 | 保留错误分类和出错上下文。服务拒绝时不伪造成功状态 |
| 生命周期 | 调用方持有输入。跨调用保存的数据须显式复制或转移所有权 |

## Lasso 工作队列与 Finalizer（github.com/rancher/lasso）

- `WorkQueue`（容量 64）：实现去重、处理中标脏重排（`dirty`）、延时入队、指数退避与优雅停机：
  - `wq_add(q, key, now_ms)`、`wq_add_after(q, key, now_ms, delay_ms)`、`wq_add_rate_limited(q, key, now_ms)`（5 ms 起步、每次翻倍、上限 60000 ms）；若键正在处理中则置 `dirty`，待 `wq_done` 后自动重新排入队尾，不丢失通知也不并发重入。
  - `wq_get(q, now_ms, out)` 返回 `1`（取出就绪键）、`0`（暂无就绪项）或 `-1`（已停机且排空）；`wq_done(q, key)` 释放处理中标记并在 `dirty` 时重排；`wq_forget(q, key)` 清零重试计数；`wq_shutdown(q)` 停止接收新键。
- `finalizer_plan(deleting, has_finalizer, handler_ok)`：返回 `0(NOOP_GONE)`、`1(ADD_FINALIZER)`、`2(SYNC_ACTIVE)`、`3(REMOVE_FINALIZER)` 或 `4(KEEP_FINALIZER_RETRY)`；删除回调失败时绝不移除 Finalizer。

## Wrangler v3 ObjectSet 归属与多对象剪枝（github.com/rancher/wrangler/v3）

- `objectset_hash(set_id, owner_gvk, owner_name, owner_ns, out)`：按上游 `wrangler/v3/pkg/apply/desiredset_apply.go` 对 `set_id + owner_gvk + owner_name + owner_ns` 计算 40 位小写十六进制 SHA-1（写入标签 `objectset.rio.cattle.io/hash`）。
- `objectset_owned(owner, item)`：同时校验 `objectset.rio.cattle.io/hash` 标签以及 `id`、`owner-gvk`、`owner-name`、`owner-namespace` 四项注解全部一致，防止仅凭标签碰撞误删外部对象。
- `objectset_plan(owner, existing, desired, ops_out)`：生成有序变更集（`1=CREATE`、`2=UPDATE`、`3=DELETE`、`0=KEEP`）；仅对不在期望集合、完全匹配归属且未标记 `objectset.rio.cattle.io/prune=false` 的现存对象生成 `DELETE`。
- `objectset_cm_doc`、`objectset_parse_list`：为 `v1/ConfigMap` 注入 `objectset.rio.cattle.io/*` 标签与注解，以及解析 `ConfigMapList` JSON 供实时多对象 Apply 与剪枝使用。

## Kubernetes Feature Gates 与 PodSecurity Admission（k8s.io/kubernetes）

- `feature_gates_apply(spec, gates)`：解析逗号分隔的 `Gate=true,Gate2=false` 开关覆写；拒绝未知开关、重复键、非法布尔值以及企图改变 `locked=true` 锁定开关的值；失败时不修改调用方门控表。
- `psa_parse_level(s)`、`psa_admit(level, pod)`：解析 `privileged`/`baseline`/`restricted` 级别（未知级别返回 `-1` 且准入默认拒绝）；`baseline` 拦截 `hostNetwork`/`hostPID`/`privileged`，`restricted` 额外要求 `runAsNonRoot=true` 且 `allowPrivilegeEscalation=false`。
