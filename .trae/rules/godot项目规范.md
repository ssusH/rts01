# 命名规则

## 目录命名
- 全小写
- 下划线分隔
- 示例：`scenes/main/`、`scripts/entities/player/`

## 文件命名

### 场景文件（.tscn）
- 格式：`功能_名称.tscn`
- 示例：`player.tscn`、`game.tscn`、`town_map.tscn`

### 脚本文件（.gd）
- 格式：`功能_名称.gd`
- 示例：`player.gd`、`town_generator.gd`

### 资源文件（.tres）
- 格式：`类型_名称.tres`
- 示例：`player_sprites.tres`、`town_tileset.tres`

### 图片文件（.png/.jpg）
- 格式：`类型_名称.png`
- 示例：`player_sprites.png`

## 节点命名
- 驼峰命名法
- 语义化名称
- 示例：`Player`、`AnimatedSprite2D`、`Camera2D`

## 动画命名
- 格式：`方向_状态`
- 示例：`down_idle`、`down_walk`、`down_attack`
- 支持方向：`down`、`up`、`left`、`right`
- 支持状态：`idle`、`walk`、`attack`

# 项目文件修改原则

## 1. 插件目录
- 插件目录（addons/）原则上不允许修改
- 如需修改插件，请先克隆副本

## 2. 场景文件
- 场景文件统一保存在 `scenes/` 目录
- 按功能模块分类子目录

## 3. 脚本文件
- 脚本文件统一保存在 `scripts/` 目录
- 按功能模块分类子目录

## 4. 资源文件
- 资源文件统一保存在 `assets/` 目录
- 相关联的资源应放在一起（如图片和动画配置）

## 5. 测试文件
- 所有测试用的场景、脚本、文档统一保存在 `tests/` 目录
- 不得与正式游戏文件混在一起
- 测试完成后根据需要决定保留或删除
