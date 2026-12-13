# k-cloud-controller

K0984 · 状态协调循环 · **实验性实现** · [MIT](LICENSE) · [生态目录](https://github.com/kense-labs/kense/tree/main/ecosystem)

对 helm.cattle.io/v1 HelmChart 的 spec.chart 做单次协调，并新增面向 lasso 的有界控制器工作队列（去重、处理中标脏重排、指数退避与停机）与 Finalizer 生命周期判定，以及面向 wrangler/v3 的 ObjectSet SHA-1 归属哈希、四项注解全匹配校验、多对象增改删计划（保护 prune=false 与外部对象）和 ConfigMap 清单编解码。未覆盖无界并发队列、任意 CRD 策略合并补丁或跨命名空间 GC 控制器。

## 使用与验证

在消费项目运行 `k add kense-labs/k-cloud-controller` 和 `k lock`，然后在源码中使用 `import cloud_controller;`。

[实现](cloud_controller.k) · [端到端示例](tests/e2e.k) · [验证记录与反例](verification/README.md)

~~~sh
k install --locked --offline
k test --locked --offline
k verify
k build --locked --offline
~~~

保留原 192 项 HelmChart 确认判据，新增 48 项 WorkQueue 判据、16 项 Finalizer 判据、16 项 ObjectSet 哈希与归属判据、64 项多对象计划与剪枝保护组合及 16 项 ConfigMap 清单编解码判据，共 352 项。真实 kube-apiserver 多对象 Apply 与剪枝由主仓库独立联测覆盖。

[设计](DESIGN.md)、[接口草案](API.md)和[验收规划](ACCEPTANCE.md)保留立项时的约定。已验证边界以当前证据为准。
