# FluidCrowd Code Wiki

## 目录

1. [项目概述](#1-项目概述)
2. [系统架构](#2-系统架构)
3. [核心模块详解](#3-核心模块详解)
4. [GPU计算管线](#4-gpu计算管线)
5. [关键类与函数](#5-关键类与函数)
6. [数据结构](#6-数据结构)
7. [依赖关系](#7-依赖关系)
8. [项目运行](#8-项目运行)
9. [核心算法原理](#9-核心算法原理)

---

## 1. 项目概述

### 1.1 项目简介

**FluidCrowd** 是一个基于 Godot 4.6 + Vulkan Compute Shader 实现的 GPU 加速流体驱动群集模拟系统。该系统能够同时模拟高达 100,000 个智能体（Agent），支持 32 个阵营的多方战斗。

### 1.2 核心特性

| 特性 | 说明 |
|------|------|
| 最大 Agent 数量 | 100,000 |
| 阵营数量 | 32 个独立阵营 |
| 目标组数量 | 32 个目标组 |
| 网格尺寸 | 800 × 480，cell_size = 8px |
| 数据布局 | SoA (Structure of Arrays) |
| 渲染技术 | MultiMesh + Radiance Cascades GI |
| 物理引擎 | 浅水方程 (SWE) 速度场 |

### 1.3 技术栈

- **引擎**: Godot 4.6 (自编译 Vulkan 后端)
- **编程语言**: GDScript + GLSL 450 Compute Shader
- **图形 API**: Vulkan
- **渲染技术**: 2D MultiMesh + 自定义 GI

---

## 2. 系统架构

### 2.1 模块层次结构

```
┌──────────────────────────────────────────────────────┐
│                    main.tscn                         │
│                    (场景层)                          │
└──────────────────────────────────────────────────────┘
						   │
						   ▼
┌──────────────────────────────────────────────────────┐
│                    crowd_sim.gd                      │
│                    (主控制器)                         │
│  • 仿真循环调度                                       │
│  • 输入处理                                           │
│  • HUD/UI 管理                                       │
│  • MultiMesh 渲染                                    │
└──────────────────────────────────────────────────────┘
		  │                    │                    │
		  ▼                    ▼                    ▼
┌─────────────────┐  ┌─────────────────┐  ┌─────────────────┐
│  gpu_agents.gd  │  │ gpu_swe_field.gd│  │    gpu_gi.gd    │
│   (Agent管理)    │  │   (流体场管理)   │  │   (GI光照管理)   │
└─────────────────┘  └─────────────────┘  └─────────────────┘
							  │
							  ▼
				   ┌─────────────────────┐
				   │sparse_tile_dispatch.│
				   │        gd           │
				   │   (稀疏调度模块)    │
				   └─────────────────────┘
```

### 2.2 核心模块职责

#### CrowdSim (crowd_sim.gd)

**职责**:
- 仿真循环主控制
- GPU 命令列表调度
- 渲染层协调
- UI/HUD 交互
- 输入事件处理

**关键流程**:
1. 初始化 RenderingDevice
2. 创建 GPUAgents、GPUSWEField、GPUGI 实例
3. 每帧执行 GPU 计算管线
4. 渲染 MultiMesh 和 GI 效果

#### GPUAgents (gpu_agents.gd)

**职责**:
- Agent 数据缓冲区管理
- GPU 空间哈希构建
- 战斗系统执行
- 转向行为计算
- MultiMesh 数据生成

#### GPUSWEField (gpu_swe_field.gd)

**职责**:
- 浅水方程 (SWE) 流体场计算
- 目标距离场管理
- 地形数据存储
- BFS 路径规划

#### GPUGI (gpu_gi.gd)

**职责**:
- Radiance Cascades 全局光照
- 动态光源投射
- 时序稳定性处理

#### SparseTileDispatch (sparse_tile_dispatch.gd)

**职责**:
- 活跃 Tile 识别与压缩
- 间接调度参数生成
- 稀疏计算优化

---

## 3. 核心模块详解

### 3.1 GPUAgents 模块

#### 类定义

```gdscript
class_name GPUAgents
extends RefCounted
```

#### 核心缓冲区

| 缓冲区 | 类型 | 用途 |
|--------|------|------|
| buf_pos_x/y | RID[2] | 位置 (双缓冲) |
| buf_vel_x/y | RID[2] | 速度 (双缓冲) |
| buf_cell_count | RID | Cell 计数 |
| buf_cell_start | RID | Cell 起始索引 |
| buf_cell_offset | RID | Cell 内偏移 |
| buf_sorted_idx | RID | 排序后索引 |
| buf_agent_info | RID | Agent 信息位域 |
| buf_damage_acc | RID | 累计伤害 |
| buf_faction_presence | RID | 阵营存在图 |

#### 核心函数

**`_init(rendering_device, max_n, cell_size, world_size)`**

初始化 GPU Agent 系统:
- 创建所有 GPU 缓冲区
- 加载计算着色器
- 计算网格尺寸

**`dispatch_build_grid(cl)`**

构建空间哈希:
1. 清零 cell_count
2. 原子计数统计
3. 前缀和计算
4. 索引散射排序

**`dispatch_density(cl)`**

计算密度场:
- 双线性 splatting
- 生成 faction_presence 位图

**`dispatch_combat(cl, dt, ...)`**

战斗系统:
- 距离场门控
- 空间哈希邻居查询
- 攻击/受伤/死亡判定

**`dispatch_steer(cl, dt, ...)`**

转向行为:
- 速度场采样
- 分离力计算
- 墙壁回避
- 位置积分

### 3.2 GPUSWEField 模块

#### 类定义

```gdscript
class_name GPUSWEField
extends RefCounted
```

#### 核心缓冲区

| 缓冲区 | 用途 |
|--------|------|
| buf_density | 密度场 |
| buf_goal_dist | 目标距离场 |
| buf_terrain | 地形数据 |
| buf_fr/fl/fd/fu | 四方向通量 |
| buf_out_vx/vy | 输出速度场 |
| buf_bfs_dist | BFS 距离 |

#### 核心函数

**`_bfs_into(dist, goals)`**

CPU 端 BFS:
- 队列式广度优先搜索
- 计算到目标的最短距离
- 填充未到达区域

**`dispatch_swe(cl, swe_dt)`**

SWE 通量计算:
- 共享内存加载 H 场
- 四方向通量更新
- 可选稀疏调度

**`dispatch_velocity(cl, num_groups)`**

速度场生成:
- 通量差分计算
- 目标梯度混合
- 密度自适应减速

### 3.3 GPUGI 模块

#### 类定义

```gdscript
class_name GPUGI
extends RefCounted
```

#### GI 渲染管线

1. **Clear**: 清空发射图
2. **Wall Mask**: 墙壁遮罩
3. **Agent Emit**: Agent 光源投射
4. **Laser Emit**: 激光光源投射
5. **JFA Seed**: 距离场种子
6. **JFA**: Jump Flood Algorithm
7. **Distance**: 距离场计算
8. **Radiance Cascades**: 辐射级联
9. **Image**: 最终 GI 图像
10. **Stabilize**: 时序稳定

#### 核心函数

**`compute_gi(agent_count, region_origin, ...)`**

执行完整 GI 管线:
- 参数更新
- 各阶段 dispatch
- 临时缓冲交换

---

## 4. GPU计算管线

### 4.1 完整渲染序列

```
┌─────────────────────────────────────────────────────────────────┐
│                    CrowdSim._process()                          │
│                      (每帧执行)                                  │
├─────────────────────────────────────────────────────────────────┤
│                                                                 │
│  Phase 0: Sparse Tile Compact (可选)                             │
│  ├─ std_compact_generic.glsl                                   │
│  └─ std_finalize_compact.glsl                                  │
│                                                                 │
│  Phase 1: Spatial Hash Build                                    │
│  ├─ agent_clear_grid.glsl  (清零)                               │
│  ├─ agent_count_cells.glsl (原子计数)                           │
│  ├─ agent_prefix_sum.glsl  (前缀和)                             │
│  └─ agent_scatter.glsl     (散射排序)                           │
│                                                                 │
│  Phase 2: Density & Faction Presence                             │
│  └─ agent_density.glsl                                         │
│                                                                 │
│  Phase 3: SWE Flux (节流 ~33ms)                                 │
│  └─ swe_flux.glsl                                             │
│                                                                 │
│  Phase 4: Velocity Field (多目标组)                              │
│  └─ swe_velocity.glsl                                          │
│                                                                 │
│  Phase 5: Combat                                                │
│  └─ agent_combat.glsl                                          │
│                                                                 │
│  Phase 6: Cell Blocked Map                                      │
│  └─ cell_blocked.glsl                                          │
│                                                                 │
│  Phase 7: DISP Flow Field                                        │
│  └─ disp_flow.glsl                                             │
│                                                                 │
│  Phase 8: Steer + Integration                                    │
│  └─ agent_steer.glsl                                           │
│                                                                 │
│  Phase 9: Build MultiMesh (GPU)                                 │
│  └─ build_multimesh.glsl                                       │
│                                                                 │
│  Phase 10: Goal BFS (轮询每组)                                   │
│  └─ goal_bfs.glsl                                              │
│                                                                 │
│  Phase 11: Overlay (可选)                                       │
│  └─ build_overlay.glsl                                         │
│                                                                 │
└─────────────────────────────────────────────────────────────────┘
```

### 4.2 Shader 列表

#### Agent 相关

| Shader | 用途 |
|--------|------|
| agent_clear_grid.glsl | 空间哈希清零 |
| agent_count_cells.glsl | 原子计数统计 |
| agent_prefix_sum.glsl | 前缀和计算 |
| agent_scatter.glsl | 索引散射 |
| agent_density.glsl | 密度计算 |
| agent_combat.glsl | 战斗系统 |
| agent_steer.glsl | 转向积分 |
| cell_blocked.glsl | 通行性标记 |
| disp_flow.glsl | 位移流向 |
| build_multimesh.glsl | MultiMesh构建 |

#### SWE 流体相关

| Shader | 用途 |
|--------|------|
| swe_flux.glsl | 通量更新 |
| swe_velocity.glsl | 速度场生成 |
| goal_bfs.glsl | BFS 距离场 |

#### GI 相关

| Shader | 用途 |
|--------|------|
| gi_clear.glsl | 清空发射图 |
| gi_agent_emit.glsl | Agent 光源 |
| gi_laser_emit.glsl | 激光光源 |
| gi_seed.glsl | JFA 种子 |
| gi_jump_flood_algorithm.glsl | 距离场 |
| gi_distance.glsl | 距离计算 |
| gi_wall_mask.glsl | 墙壁遮罩 |
| gi_rc_cube_a.glsl | 辐射级联 |
| gi_rc_image.glsl | GI 图像 |
| gi_stabilize.glsl | 时序稳定 |

#### 工具类

| Shader | 用途 |
|--------|------|
| std_compact_generic.glsl | 通用 Tile 压缩 |
| std_compact_tiles.glsl | Tile 坐标压缩 |
| std_finalize_compact.glsl | Indirect 参数 |
| build_overlay.glsl | 调试叠加层 |

---

## 5. 关键类与函数

### 5.1 CrowdSim 类

#### 构造函数/初始化

**`_ready()`**
- 创建 RenderingDevice
- 初始化 Factions
- 创建 GPU 子系统
- 生成 Agent
- 构建城堡地形
- 设置 HUD

**`_setup_factions()`**
- 初始化联盟掩码
- 设置阵营到组的映射
- 生成阵营颜色

#### 仿真控制

**`_process(dt)`**
主仿真循环，详见 [GPU计算管线](#4-gpu计算管线)

**`_toggle_pause()`**
切换暂停状态

**`_reset_sim()`**
重置模拟:
- 重置通量场
- 清除地形
- 重新生成城堡
- 重生 Agent

#### Agent 管理

**`_spawn_agents()`**
生成 Agent:
- 分配阵营
- 放置位置 (城堡中心或随机)
- 随机装备生成
- 初始化战斗属性

**`_upload_combat()`**
上传战斗数据到 GPU

#### 地形编辑

**`_apply_brush(world_pos)`**
应用画刷绘制:
- 支持墙壁/擦除模式
- 圆形画刷区域
- 标记 terrain_dirty

**`_flush_paint()`**
提交地形更改到 GPU

**`_rebuild_wall_texture()`**
重建墙壁纹理

#### UI/输入

**`_unhandled_input(event)`**
处理输入:
- 键盘快捷键
- 鼠标选择
- 画刷绘制
- 相机控制

### 5.2 GPUAgents 类

#### 初始化

**`_init(rendering_device, max_n, cell_size, world_size)`**
初始化 Agent 系统

**`_create_buffers()`**
创建所有 GPU 缓冲区

**`_load_shaders()`**
加载所有计算着色器

**`build_uniform_sets()`**
构建 Uniform Set

#### 数据传输

**`upload_agents(positions, velocities, count)`**
上传 Agent 初始数据

**`upload_combat_data(...)`**
上传战斗系统数据

**`readback_positions()`**
读取 Agent 当前位置

**`swap_buffers()`**
交换双缓冲

#### Dispatch 函数

| 函数 | 对应 Shader |
|------|-------------|
| dispatch_build_grid | agent_clear/count/prefix/scatter |
| dispatch_density | agent_density |
| dispatch_combat | agent_combat |
| dispatch_cell_blocked | cell_blocked |
| dispatch_disp_flow | disp_flow |
| dispatch_steer | agent_steer |
| dispatch_build_mm | build_multimesh |

### 5.3 GPUSWEField 类

#### 初始化

**`_init(rendering_device, width, height, cell_size, max_groups)`**
初始化 SWE 场

**`_init_gpu()`**
创建 GPU 资源和 Shader

#### 地形管理

**`add_wall(x0, y0, x1, y1)`**
添加墙壁区域

**`idx(x, y)`**
计算网格索引

#### 目标场

**`build_goal_field(goals)`**
构建单目标距离场

**`build_all_goal_fields(group_goals)`**
构建多目标距离场

**`_bfs_into(dist, goals)`**
BFS 距离计算

**`_compute_gradient_for(dist, group)`**
计算梯度场

#### Dispatch

**`dispatch_swe(cl, swe_dt)`**
执行 SWE 通量计算

**`dispatch_velocity(cl, num_groups)`**
生成速度场

**`dispatch_goal_bfs(cl, target_group, num_factions)`**
GPU BFS 目标搜索

### 5.4 GPUGI 类

#### 初始化

**`_init(rendering_device, width, height, cascade_size, num_cascades)`**
初始化 GI 系统

#### GI 管线

**`compute_gi(agent_count, region_origin, region_size, ...)`**
执行完整 GI 渲染管线

#### Debug

**`get_output_image()`**
获取输出图像

---

## 6. 数据结构

### 6.1 Agent 信息位域

```gdscript
// agent_info 32-bit 位域布局
Bit  0    : alive/dead 标志
Bits 1-5  : faction (0-31)
Bit  6    : has_melee 标志
Bit  7    : has_ranged 标志
Bit  8    : has_shield 标志
Bit  9    : is_attacking 标志
Bit 10    : is_displaced 标志
Bits 11-31: 保留
```

### 6.2 装备数据库

```gdscript
const EQUIP_DB := {
	Equip.SWORD:    { "melee": true,  "range": 20.0,  "damage": 15.0, "cooldown": 0.8 },
	Equip.SPEAR:    { "melee": true,  "range": 30.0,  "damage": 12.0, "cooldown": 1.0 },
	Equip.BOW:      { "melee": false, "range": 100.0, "damage": 8.0,  "cooldown": 1.2 },
	Equip.CROSSBOW: { "melee": false, "range": 70.0,  "damage": 18.0, "cooldown": 2.0 },
	Equip.SHIELD:   { "melee": false, "range": 0.0,   "damage": 0.0,  "cooldown": 0.0 },
}
```

### 6.3 Uniform Buffer 布局

#### agent_steer.glsl Set 0

| Binding | Buffer | 说明 |
|---------|--------|------|
| 0 | pos_x_in | 输入位置 X |
| 1 | pos_y_in | 输入位置 Y |
| 2 | vel_x_in | 输入速度 X |
| 3 | vel_y_in | 输入速度 Y |
| 4-7 | pos/vel_out | 输出位置/速度 |
| 8 | cs_buf | Cell 起始索引 |
| 9 | cc_buf | Cell 计数 |
| 10 | si_buf | 排序索引 |
| 11 | terrain | 地形数据 |
| 12 | stall | 停滞计时 |

#### agent_steer.glsl Set 1

| Binding | Buffer | 说明 |
|---------|--------|------|
| 0 | agent_info | Agent 信息 |
| 1 | out_vx_all | 速度场 X (多组) |
| 2 | out_vy_all | 速度场 Y (多组) |
| 3 | fac_to_group | 阵营→组映射 |
| 4 | corpse_map | 尸体位置图 |
| 5 | cell_attacker | Cell 占据图 |
| 6 | cooldown_buf | 攻击冷却 |
| 7 | cell_blocked | 通行性图 |
| 8-9 | disp_vx/vy | 位移速度场 |

### 6.4 MultiMesh Buffer 格式

每个 Agent 12 floats:
```
Transform2D (6 floats):
  [0] cos(rotation) * scale_x
  [1] sin(rotation) * scale_x
  [2] -sin(rotation) * scale_y
  [3] cos(rotation) * scale_y
  [4] translation_x
  [5] translation_y

Color (4 floats):
  [6] r
  [7] g
  [8] b
  [9] a
```

---

## 7. 依赖关系

### 7.1 模块依赖图

```
crowd_sim.gd
├── gpu_agents.gd
│   ├── GPU Buffers (RID)
│   └── GLSL Shaders
│       ├── agent_clear_grid.glsl
│       ├── agent_count_cells.glsl
│       ├── agent_prefix_sum.glsl
│       ├── agent_scatter.glsl
│       ├── agent_density.glsl
│       ├── agent_combat.glsl
│       ├── agent_steer.glsl
│       ├── cell_blocked.glsl
│       ├── disp_flow.glsl
│       └── build_multimesh.glsl
│
├── gpu_swe_field.gd
│   ├── GPU Buffers (RID)
│   ├── sparse_tile_dispatch.gd
│   └── GLSL Shaders
│       ├── swe_flux.glsl
│       ├── swe_velocity.glsl
│       ├── goal_bfs.glsl
│       └── std_compact_*.glsl
│
└── gpu_gi.gd
	└── GLSL Shaders (GI相关)
```

### 7.2 外部依赖

- Godot 4.6 (自编译 Vulkan 支持)
- Vulkan 兼容 GPU
- 操作系统: Windows/macOS/Linux

---

## 8. 项目运行

### 8.1 环境要求

1. **Godot 4.6** (需自编译启用 Vulkan)
2. **Vulkan 兼容显卡**
3. **内存**: 建议 8GB+

### 8.2 启动命令

```powershell
# Windows
& "path/to/godot.exe" --path "path/to/FluidCrowd"
```

```bash
# Linux/macOS
./godot --path ./FluidCrowd
```

### 8.3 导出命令

```powershell
& "godot.exe" --path "FluidCrowd" --headless --export-release "Windows Desktop" "build/FluidCrowd.exe"
```

### 8.4 操作指南

#### 键盘快捷键

| 按键 | 功能 |
|------|------|
| Space | 暂停/继续 |
| R | 重置模拟 |
| D | 密度热力图 |
| V | 速度场 |
| G | 目标距离场 |
| L | 切换 GI |
| F12 | 截图 |
| 1 | 画刷: 无 |
| 2 | 画刷: 墙壁 |
| 3 | 画刷: 擦除 |

#### 鼠标操作

| 操作 | 功能 |
|------|------|
| 左键点击 | 选择 Agent |
| 右键点击 | 取消选择 |
| 滚轮 | 缩放/画刷大小 |
| 中键拖拽 | 平移相机 |
| 左键拖拽 | 画刷绘制 |
| 右键拖拽 | 画刷擦除 |

### 8.5 配置参数

可通过右侧面板调整:
- Agent 数量 (50 - 100,000)
- 城堡模板 PNG
- 城堡大小 (20-120)
- 音乐音量
- GI 精度
- 密度/速度显示

---

## 9. 核心算法原理

### 9.1 浅水方程 (SWE) 速度场

**原理**: 将 Agent 密度视为水面高度，叠加目标势能和地形壁。通过四方向通量传播形成自然流动。

**高度场计算**:
```
H = density * density_scale + goal_dist * goal_scale + terrain * wall_scale
```

**通量更新**:
```glsl
// 对于每个方向
flux = clamp(damping * flux + dt * gravity / cell_size * (H_center - H_neighbor), 0, max_flux)
```

### 9.2 空间哈希 (Spatial Hash)

**目的**: 实现 O(1) 邻居查询

**4-Pass 算法**:
1. **Clear**: 清零计数
2. **Count**: 原子 +1 统计
3. **Prefix Sum**: 计算起始索引
4. **Scatter**: 索引写入排序数组

### 9.3 战斗系统

**距离场门控**: 仅对范围内 Agent 进行索敌计算

**阵营 Presence 位图**: 32-bit 位掩码快速判断敌我

### 9.4 Radiance Cascades GI

**流程**:
1. **发射图构建**: Agent 作为点光源投射
2. **JFA 距离场**: Jump Flood Algorithm 计算最近遮挡距离
3. **级联构建**: 6-face 立方体贴图金字塔
4. **时序稳定**: 历史帧混合减少闪烁

### 9.5 稀疏 Tile 调度

**目的**: 跳过空闲区域，减少 GPU 计算量

**流程**:
1. 扫描活跃 Tile
2. 压缩坐标到线性列表
3. 生成 Indirect Dispatch 参数
4. 仅调度活跃 Tile

---

## 附录

### A. Shader 编译要求

- Vulkan Compute Shader 支持
- GLSL 450 兼容
- Storage Buffer / Image 访问权限

### B. 性能优化技巧

1. **双缓冲**: 避免读写竞争
2. **共享内存**: SWE flux 使用 local memory
3. **稀疏调度**: 跳过空闲 Tile
4. **GPU MultiMesh**: 避免 CPU readback
5. **Push Constants**: 减少 Uniform 传输

### C. 调试工具

- 内置 FPS/GPU 耗时显示
- 密度/速度场可视化
- Agent 选择详情查看
- GI Debug 图像导出

---

*文档版本: 1.0*
*最后更新: 2026-05-23*
