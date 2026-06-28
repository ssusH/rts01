#[compute]
#version 450

layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;

layout(set = 0, binding = 0, std430) restrict readonly buffer B0 { float pos_x[]; };
layout(set = 0, binding = 1, std430) restrict readonly buffer B1 { float pos_y[]; };
layout(set = 0, binding = 2, std430) restrict readonly buffer B2 { uint type_id[]; };
layout(set = 0, binding = 3, std430) restrict readonly buffer B3 { float target_positions[]; };
layout(set = 0, binding = 4, std430) restrict readonly buffer B4 { float type_params[]; };
layout(set = 0, binding = 5, std430) restrict readonly buffer B5 { float hero_params[]; };
layout(set = 0, binding = 6, std430) restrict buffer B6 { float monster_health[]; };
layout(set = 0, binding = 7, std430) restrict buffer B7 { int target_damage_accum[]; };
layout(set = 0, binding = 8, std430) restrict readonly buffer B8 { float combat_effects[]; };
layout(set = 0, binding = 9, std430) restrict buffer B9 { int damage_number_event_count[]; };
layout(set = 0, binding = 10, std430) restrict writeonly buffer B10 { float damage_number_events[]; };
layout(set = 0, binding = 11, std430) restrict buffer B11 { float damage_number_accum[]; };
layout(set = 0, binding = 12, std430) restrict readonly buffer B12 { float terrain_damage[]; };
layout(set = 0, binding = 13, std430) restrict readonly buffer B13 { float target_states[]; };
layout(set = 0, binding = 14, std430) restrict readonly buffer B14 { int selected_target_ids[]; };
layout(set = 0, binding = 15, std430) restrict buffer B15 { int taunt_target_ids[]; };
layout(set = 0, binding = 16, std430) restrict buffer B16 { float taunt_remaining[]; };
layout(set = 0, binding = 17, std430) restrict buffer B17 { int flying_states[]; };
layout(set = 0, binding = 18, std430) restrict buffer B18 { float silence_remaining[]; };

layout(push_constant, std430) uniform Params {
	int agent_count;
	int hero_count;
	int type_count;
	float dt;
	int damage_scale;
	int ultimate_active;
	float ultimate_x;
	float ultimate_y;
	float ultimate_radius;
	float ultimate_damage;
	int effect_count;
	int damage_number_capture;
	int damage_number_event_limit;
	int grid_w;
	int grid_h;
	int target_count;
	float tile_w;
	float tile_h;
	float origin_x;
	float origin_y;
};

ivec2 world_to_cell(vec2 p) {
	vec2 local = p - vec2(origin_x, origin_y);
	float cx = local.x / tile_w + local.y / tile_h;
	float cy = local.y / tile_h - local.x / tile_w;
	return ivec2(int(floor(cx + 0.5)), int(floor(cy + 0.5)));
}

void main() {
	uint i = gl_GlobalInvocationID.x;
	if (int(i) >= agent_count) return;

	float hp = monster_health[i];
	if (hp <= 0.0) return;

	uint layer = type_id[i];
	int type_base = int(layer) * 9;
	float monster_attack_range = type_params[type_base + 2];
	float monster_attack_damage = type_params[type_base + 3];
	float monster_attack_speed = type_params[type_base + 4];

	vec2 pos = vec2(pos_x[i], pos_y[i]);
	float damage_taken = 0.0;
	ivec2 terrain_cell = world_to_cell(pos);
	if (flying_states[i] == 0 && terrain_cell.x >= 0 && terrain_cell.y >= 0 && terrain_cell.x < grid_w && terrain_cell.y < grid_h) {
		float applied_damage = max(terrain_damage[terrain_cell.y * grid_w + terrain_cell.x], 0.0) * dt;
		hp -= applied_damage;
		damage_taken += applied_damage;
	}
	if (ultimate_active != 0) {
		vec2 ultimate_center = vec2(ultimate_x, ultimate_y);
		if (dot(ultimate_center - pos, ultimate_center - pos) <= ultimate_radius * ultimate_radius) {
			hp -= ultimate_damage;
			damage_taken += ultimate_damage;
		}
	}
	for (int e = 0; e < effect_count; e++) {
		int eb = e * 16;
		vec2 center = vec2(combat_effects[eb], combat_effects[eb + 1]);
		float radius = combat_effects[eb + 2];
		float damage = combat_effects[eb + 3];
		float mode = combat_effects[eb + 4];
		float shape = combat_effects[eb + 7];
		int effect_kind = int(combat_effects[eb + 12] + 0.5);
		int status_target_id = int(combat_effects[eb + 13]);
		float status_duration = combat_effects[eb + 14];
		if (radius <= 0.0) continue;
		bool hit = false;
		if (shape > 0.5) {
			vec2 direction = normalize(vec2(combat_effects[eb + 8], combat_effects[eb + 9]));
			vec2 offset = pos - center;
			float forward = dot(offset, direction);
			float sideways = abs(dot(offset, vec2(-direction.y, direction.x)));
			hit = forward >= 0.0 && forward <= combat_effects[eb + 10] && sideways <= combat_effects[eb + 11] * 0.5;
		} else {
			hit = dot(center - pos, center - pos) <= radius * radius;
		}
		if (hit) {
			if (effect_kind == 0 && damage > 0.0) {
				float applied_damage = (mode < 0.5) ? damage : damage * dt;
				hp -= applied_damage;
				damage_taken += applied_damage;
			} else if (effect_kind == 1 && status_target_id >= 0 && status_target_id < hero_count && target_states[status_target_id] > 0.5) {
				taunt_target_ids[i] = status_target_id;
				taunt_remaining[i] = max(taunt_remaining[i], status_duration);
			} else if (effect_kind == 2) {
				flying_states[i] = 0;
			} else if (effect_kind == 3) {
				flying_states[i] = 1;
			} else if (effect_kind == 4) {
				silence_remaining[i] = max(silence_remaining[i], status_duration);
			}
		}
	}

	int best_hero = -1;
	float best_dist = 1e30;
	for (int h = 0; h < hero_count; h++) {
		int hb = h * 5;
		if (hero_params[hb + 4] <= 0.5) continue;
		vec2 hero_pos = vec2(target_positions[h * 2], target_positions[h * 2 + 1]);
		float d2 = dot(hero_pos - pos, hero_pos - pos);

		float hero_range = hero_params[hb + 1];
		if (d2 <= hero_range * hero_range) {
			float hero_damage = hero_params[hb];
			float hero_attack_speed = hero_params[hb + 2];
			float applied_damage = hero_damage * hero_attack_speed * dt;
			hp -= applied_damage;
			damage_taken += applied_damage;
		}

		if (d2 < best_dist) {
			best_dist = d2;
			best_hero = h;
		}
	}

	monster_health[i] = hp;
	if (damage_taken > 0.0) {
		damage_number_accum[i] += damage_taken;
	}
	if (damage_number_capture != 0 && damage_number_accum[i] > 0.01) {
		int slot = atomicAdd(damage_number_event_count[0], 1);
		if (slot < damage_number_event_limit) {
			int event_base = slot * 3;
			damage_number_events[event_base] = pos.x;
			damage_number_events[event_base + 1] = pos.y;
			damage_number_events[event_base + 2] = damage_number_accum[i];
			damage_number_accum[i] = 0.0;
		}
	}

	int selected_target = selected_target_ids[i];
	if (selected_target >= 0 && selected_target < target_count && target_states[selected_target] > 0.5 && hp > 0.0) {
		vec2 selected_target_pos = vec2(target_positions[selected_target * 2], target_positions[selected_target * 2 + 1]);
		float range_sq = monster_attack_range * monster_attack_range;
		if (dot(selected_target_pos - pos, selected_target_pos - pos) <= range_sq) {
			int damage = int(monster_attack_damage * monster_attack_speed * dt * float(damage_scale) + 0.5);
			if (damage > 0) {
				atomicAdd(target_damage_accum[selected_target], damage);
			}
		}
	}
}
