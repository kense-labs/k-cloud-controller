# k-cloud-controller

K0984 · 状态协调循环 · **实验性实现** · [MIT](LICENSE) · [生态目录](https://github.com/kense-labs/kense/tree/main/ecosystem)

对 helm.cattle.io/v1 HelmChart 的 spec.chart 做单次协调。调用方提供已确认的快照与已连接套接字。缺失时创建，相同目标不写，修改携带 UID 与资源版本。仅在应答身份、版本和目标均匹配时发布新状态。每次调用接管连接，超时或冲突后须重新读取服务端状态。仅 HTTP/1.1 定长应答，未含 TLS、鉴权、自动重试、安装结果或其他字段协调。

## 使用与验证

在消费项目运行 `k add kense-labs/k-cloud-controller` 和 `k lock`，然后在源码中使用 `import cloud_controller;`。

[实现](cloud_controller.k) · [端到端示例](tests/e2e.k) · [验证记录与反例](verification/README.md)

~~~sh
k install --locked --offline
k test --locked --offline
k verify
k build --locked --offline
~~~

六种响应状态、初始有无对象、两类 UID、版本、来源及命名空间，核对确认结果和失败保留。另以回环验证 POST、无写入、PATCH、409、超时和连接回收。未操作真实集群。

[设计](DESIGN.md)、[接口草案](API.md)和[验收规划](ACCEPTANCE.md)保留立项时的约定。已验证边界以当前证据为准。
