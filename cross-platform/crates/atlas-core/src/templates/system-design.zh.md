## 系统边界 <!-- atlas:key=context -->

### [核心] 服务目标 <!-- atlas:key=requirements -->

写下调用方、关键负载和可量化的服务目标。标记系统负责的输入与输出。

## 架构取舍 <!-- atlas:key=architecture -->

### [待定] 接口与数据流 <!-- atlas:key=interface -->

画出主链路，注明数据所有权、接口契约和失败重试边界。

**评估权重** <!-- atlas:key=weights -->

| 指标 | 权重 |
| --- | ---: |
| 可靠性 | 40% |
| 可维护性 | 35% |
| 成本 | 25% |

## 运行和验证 <!-- atlas:key=operations -->

### [风险] 故障恢复 <!-- atlas:key=failure -->

为最可能的故障写下监测信号、降级行为和恢复验证。
