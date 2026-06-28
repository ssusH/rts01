# AI动画生成指令模板

## 【标准指令】

请按照以下规范生成Godot的SpriteFrames资源文件：

### 输入信息
- 精灵图路径：[请替换为你的图片路径]
- 输出文件路径：[请替换为输出路径]

### 规范要求（严格遵守）
1. 帧大小：128x128像素
2. 每行8帧
3. 动画列表和帧范围：
   - down_idle: 帧0-3，循环，速度8.0
   - down_walk: 帧4-7，循环，速度8.0
   - down_attack: 帧8-11，不循环，速度8.0
   - up_idle: 帧12-15，循环，速度8.0
   - up_walk: 帧16-19，循环，速度8.0
   - up_attack: 帧20-23，不循环，速度8.0
   - left_idle: 帧24-27，循环，速度8.0
   - left_walk: 帧28-31，循环，速度8.0
   - left_attack: 帧32-35，不循环，速度8.0
   - right_idle: 帧36-39，循环，速度8.0
   - right_walk: 帧40-43，循环，速度8.0
   - right_attack: 帧44-47，不循环，速度8.0

### 输出要求
- 完整的.tres资源文件内容
- 格式与现有项目中的player_sprites.tres保持一致

---

## 【使用示例】

请按照以下规范生成Godot的SpriteFrames资源文件：

### 输入信息
- 精灵图路径：res://enemy_sprites.png
- 输出文件路径：res://enemy_sprites.tres

### 规范要求（严格遵守）
1. 帧大小：128x128像素
2. 每行8帧
3. 动画列表和帧范围：
   - down_idle: 帧0-3，循环，速度8.0
   - down_walk: 帧4-7，循环，速度8.0
   - down_attack: 帧8-11，不循环，速度8.0
   - up_idle: 帧12-15，循环，速度8.0
   - up_walk: 帧16-19，循环，速度8.0
   - up_attack: 帧20-23，不循环，速度8.0
   - left_idle: 帧24-27，循环，速度8.0
   - left_walk: 帧28-31，循环，速度8.0
   - left_attack: 帧32-35，不循环，速度8.0
   - right_idle: 帧36-39，循环，速度8.0
   - right_walk: 帧40-43，循环，速度8.0
   - right_attack: 帧44-47，不循环，速度8.0

### 输出要求
- 完整的.tres资源文件内容
- 格式与player_sprites.tres保持一致
