# k-cloud-controller

K0984 · 状态协调循环 · **实验性实现** · [MIT](LICENSE) · [生态目录](https://github.com/kense-labs/kense/tree/main/ecosystem)

对 helm.cattle.io/v1 HelmChart 做单次协调，提供面向 lasso 的有界工作队列与 Finalizer 生命周期判定、面向 wrangler/v3 的 ObjectSet SHA-1 归属哈希与多对象增改删计划，并新增面向 k8s.io/kubernetes 的 FeatureGate 开关解析（锁定门控保护与原子应用）与 PodSecurity Admission（privileged/baseline/restricted）准入判定。

## 使用与验证

在消费项目运行 `k add kense-labs/k-cloud-controller` 和 `k lock`，然后在源码中使用 `import cloud_controller;`。

[实现](cloud_controller.k) · [端到端示例](tests/e2e.k) · [验证记录与反例](verification/README.md)

~~~sh
k install --locked --offline
k test --locked --offline
k verify
k build --locked --offline
~~~

保留原 352 项 HelmChart、WorkQueue、Finalizer 与 ObjectSet 判据，新增 32 项 FeatureGate 覆写与锁定保护判据及 32 项 PodSecurity 准入判据，共 416 项。

[设计](DESIGN.md)、[接口草案](API.md)和[验收规划](ACCEPTANCE.md)保留立项时的约定。已验证边界以当前证据为准。
