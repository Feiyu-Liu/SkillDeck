---
name: webapp-testing
description: 使用 Playwright 与本地 Web 应用交互并进行测试的工具包。支持验证前端功能、调试界面行为、截取浏览器截图以及查看浏览器日志。
license: 完整条款见 LICENSE.txt
---

# Web 应用测试

测试本地 Web 应用时，请编写原生的 Python Playwright 脚本。

**可用的辅助脚本**：
- `scripts/with_server.py`：管理服务器生命周期（支持多个服务器）

**始终先用 `--help` 运行脚本**以了解用法。在尝试运行脚本并确认必须定制方案之前，不要阅读源代码。这些脚本可能非常大，会占用你的上下文窗口。它们应当作为黑盒脚本直接调用，而不是读入上下文。

## 决策树：选择合适的方法

```
用户任务 → 是静态 HTML 吗？
    ├─ 是 → 直接读取 HTML 文件，确定选择器
    │       ├─ 成功 → 使用选择器编写 Playwright 脚本
    │       └─ 失败或不完整 → 按动态应用处理（见下）
    │
    └─ 否（动态应用）→ 服务器已在运行吗？
        ├─ 否 → 运行：python scripts/with_server.py --help
        │       然后使用辅助脚本并编写精简的 Playwright 脚本
        │
        └─ 是 → 先侦察，再行动：
            1. 打开页面并等待 networkidle
            2. 截图或检查 DOM
            3. 从渲染结果中确定选择器
            4. 使用找到的选择器执行操作
```

## 示例：使用 with_server.py

启动服务器前，先运行 `--help`，再使用辅助脚本：

**单个服务器：**
```bash
python scripts/with_server.py --server "npm run dev" --port 5173 -- python your_automation.py
```

**多个服务器（例如后端加前端）：**
```bash
python scripts/with_server.py \
  --server "cd backend && python server.py" --port 3000 \
  --server "cd frontend && npm run dev" --port 5173 \
  -- python your_automation.py
```
