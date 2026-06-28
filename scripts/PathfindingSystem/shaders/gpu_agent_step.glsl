#[compute]
#version 450

layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;

layout(set = 0, binding = 0, std430) restrict readonly  buffer B0  { float pos_x_in[]; };
layout(set = 0, binding = 1, std430) restrict readonly  buffer B1  { float pos_y_in[]; };
layout(set = 0, binding = 2, std430) restrict readonly  buffer B2  { float vel_x_in[]; };
layout(set = 0, binding = 3, std430) restrict readonly  buffer B3  { float vel_y_in[]; };
layout(set = 0, binding = 4, std430) restrict writeonly buffer B4  { float pos_x_out[]; };
layout(set = 0, binding = 5, std430) restrict writeonly buffer B5  { float pos_y_out[]; };
layout(set = 0, binding = 6, std430) restrict writeonly buffer B6  { float vel_x_out[]; };
layout(set = 0, binding = 7, std430) restrict writeonly buffer B7  { float vel_y_out[]; };
layout(set = 0, binding = 8, std430) restrict readonly  buffer B8  { uint  type_id[]; };
layout(set = 0, binding = 9, std430) restrict readonly  buffer B9  { float field_dirs[]; };
layout(set = 0, binding = 10, std430) restrict readonly buffer B10 { uint  layer_blocked[]; };
layout(set = 0, binding = 11, std430) restrict readonly buffer B11 { float target_positions[]; };
layout(set = 0, binding = 12, std430) restrict readonly buffer B12 { float type_params[]; };
layout(set = 0, binding = 13, std430) restrict readonly buffer B13 { uint cell_counts[]; };
layout(set = 0, binding = 14, std430) restrict readonly buffer B14 { uint cell_agents[]; };
layout(set = 0, binding = 15, std430) restrict readonly buffer B15 { uint terrain_flags[]; };
layout(set = 0, binding = 16, std430) restrict readonly buffer B16 { float terrain_speed[]; };
layout(set = 0, binding = 17, std430) restrict buffer B17 { uint destructible_damage_accum[]; };
layout(set = 0, binding = 18, std430) restrict readonly buffer B18 { float target_states[]; };
layout(set = 0, binding = 19, std430) restrict buffer B19 { int selected_target_ids[]; };
layout(set = 0, binding = 20, std430) restrict buffer B20 { int taunt_target_ids[]; };
layout(set = 0, binding = 21, std430) restrict buffer B21 { float taunt_remaining[]; };
layout(set = 0, binding = 22, std430) restrict readonly buffer B22 { int flying_states[]; };
layout(set = 0, binding = 23, std430) restrict buffer B23 { float silence_remaining[]; };

layout(push_constant, std430) uniform Params {
	int agent_count;
	int grid_w;
	int grid_h;
	int cell_count;
	float tile_w;
	float tile_h;
	float origin_x;
	float origin_y;
	float dt;
	uint frame_seed;
	int target_count;
	int type_count;
	int hero_count;
	int max_cell_agents;
	int _pad1;
	int _pad2;
	int _pad3;
	int _pad4;
	int _pad5;
	int _pad6;
};

uint pcg(uint v) {
	uint s = v * 747796405u + 2891336453u;
	uint w = ((s >> ((s >> 28u) + 4u)) ^ s) * 277803737u;
	return (w >> 22u) ^ w;
}

float rand01(uint seed) {
	return float(pcg(seed)) / 4294967295.0;
}

vec2 cell_to_world(ivec2 c) {
	float x = float(c.x - c.y) * tile_w * 0.5 + origin_x;
	float y = float(c.x + c.y) * tile_h * 0.5 + origin_y;
	return vec2(x, y);
}

vec2 world_to_cell_f(vec2 p) {
	vec2 local = p - vec2(origin_x, origin_y);
	float cx = local.x / tile_w + local.y / tile_h;
	float cy = local.y / tile_h - local.x / tile_w;
	return vec2(cx, cy);
}

ivec2 world_to_cell(vec2 p) {
	vec2 c = world_to_cell_f(p);
	return ivec2(int(floor(c.x + 0.5)), int(floor(c.y + 0.5)));
}

int cell_index(ivec2 c) {
	return c.y * grid_w + c.x;
}

bool inside(ivec2 c) {
	return c.x >= 0 && c.y >= 0 && c.x < grid_w && c.y < grid_h;
}

bool blocked(uint layer, ivec2 c) {
	if (!inside(c)) return true;
	return layer_blocked[int(layer) * cell_count + cell_index(c)] != 0u;
}

bool destructible(ivec2 c) {
	return inside(c) && (terrain_flags[cell_index(c)] & 1u) != 0u;
}

int find_destructible_hit(ivec2 next_c, vec2 pos, vec2 travel) {
	if (destructible(next_c)) return cell_index(next_c);
	if (dot(travel, travel) <= 0.0001) return -1;
	vec2 forward = normalize(travel);
	int best_hit = -1;
	float best_distance = 1.0e20;
	for (int oy = -1; oy <= 1; oy++) {
		for (int ox = -1; ox <= 1; ox++) {
			ivec2 candidate = next_c + ivec2(ox, oy);
			if (!destructible(candidate)) continue;
			vec2 offset = cell_to_world(candidate) - pos;
			float distance_sq = dot(offset, offset);
			if (dot(offset, forward) >= 0.0 && distance_sq < best_distance) {
				best_distance = distance_sq;
				best_hit = cell_index(candidate);
			}
		}
	}
	return best_hit;
}

vec2 sample_field(uint target_id, uint layer, vec2 pos) {
	vec2 cell_pos = world_to_cell_f(pos);
	float sx = clamp(cell_pos.x, 0.5, float(grid_w) - 1.5);
	float sy = clamp(cell_pos.y, 0.5, float(grid_h) - 1.5);
	int x0 = clamp(int(floor(sx)), 0, grid_w - 2);
	int y0 = clamp(int(floor(sy)), 0, grid_h - 2);
	int x1 = x0 + 1;
	int y1 = y0 + 1;
	float fx = sx - float(x0);
	float fy = sy - float(y0);
	int field = int(target_id) * type_count + int(layer);
	int base = field * cell_count * 2;
	int i00 = base + (y0 * grid_w + x0) * 2;
	int i10 = base + (y0 * grid_w + x1) * 2;
	int i01 = base + (y1 * grid_w + x0) * 2;
	int i11 = base + (y1 * grid_w + x1) * 2;
	vec2 d00 = vec2(field_dirs[i00], field_dirs[i00 + 1]);
	vec2 d10 = vec2(field_dirs[i10], field_dirs[i10 + 1]);
	vec2 d01 = vec2(field_dirs[i01], field_dirs[i01 + 1]);
	vec2 d11 = vec2(field_dirs[i11], field_dirs[i11 + 1]);
	vec2 d = d00 * (1.0 - fx) * (1.0 - fy)
	       + d10 * fx * (1.0 - fy)
	       + d01 * (1.0 - fx) * fy
	       + d11 * fx * fy;
	float len_d = length(d);
	return (len_d > 0.001) ? d / len_d : vec2(0.0);
}

void main() {
	uint i = gl_GlobalInvocationID.x;
	if (int(i) >= agent_count) return;

	uint layer = type_id[i];
	int type_base = int(layer) * 9;
	float speed = type_params[type_base];
	float radius = type_params[type_base + 1];
	float attack_range = type_params[type_base + 2];
	float can_destroy_obstacles = type_params[type_base + 5];
	float obstacle_damage = type_params[type_base + 6];
	int target_mask = int(type_params[type_base + 7] + 0.5);
	bool flying = flying_states[i] != 0;
	float silence_time = max(silence_remaining[i] - dt, 0.0);
	silence_remaining[i] = silence_time;

	vec2 pos = vec2(pos_x_in[i], pos_y_in[i]);
	vec2 vel = vec2(vel_x_in[i], vel_y_in[i]);
	ivec2 terrain_cell = world_to_cell(pos);
	if (!flying && inside(terrain_cell)) speed *= clamp(terrain_speed[cell_index(terrain_cell)], 0.01, 1.0);

	int chosen_target = -1;
	if (taunt_remaining[i] > 0.0) {
		taunt_remaining[i] = max(taunt_remaining[i] - dt, 0.0);
		int forced_target = taunt_target_ids[i];
		if (forced_target >= 0 && forced_target < hero_count && target_states[forced_target] > 0.5) {
			chosen_target = forced_target;
		} else {
			taunt_target_ids[i] = -1;
			taunt_remaining[i] = 0.0;
		}
	}
	float best_target_dist = 1.0e30;
	if (chosen_target < 0) {
		for (int t = 0; t < target_count; t++) {
			int type_bit = (t < hero_count) ? 1 : 2;
			if (target_states[t] <= 0.5 || (target_mask & type_bit) == 0) continue;
			vec2 candidate = vec2(target_positions[t * 2], target_positions[t * 2 + 1]);
			float dist = dot(candidate - pos, candidate - pos);
			if (dist < best_target_dist) {
				best_target_dist = dist;
				chosen_target = t;
			}
		}
	}
	selected_target_ids[i] = chosen_target;
	if (chosen_target < 0) {
		vel = mix(vel, vec2(0.0), clamp(dt * 8.0, 0.0, 1.0));
		pos_x_out[i] = pos.x;
		pos_y_out[i] = pos.y;
		vel_x_out[i] = vel.x;
		vel_y_out[i] = vel.y;
		return;
	}
	uint target_id = uint(chosen_target);
	vec2 target = vec2(target_positions[chosen_target * 2], target_positions[chosen_target * 2 + 1]);

	vec2 desired = flying ? vec2(0.0) : sample_field(target_id, layer, pos) * speed;
	if (flying) {
		vec2 to_target = target - pos;
		float lt = length(to_target);
		if (lt > 0.001) desired = to_target / lt * speed;
	}
	if (dot(desired, desired) < 0.001) {
		vec2 to_target = target - pos;
		float lt = length(to_target);
		if (lt > 0.001) desired = to_target / lt * speed * 0.55;
	}

	vec2 sep = vec2(0.0);
	int sep_count = 0;
	ivec2 agent_cell = world_to_cell(pos);
	for (int oy = -1; oy <= 1; oy++) {
		for (int ox = -1; ox <= 1; ox++) {
			ivec2 nc = agent_cell + ivec2(ox, oy);
			if (!inside(nc)) continue;
			int hash = cell_index(nc);
			int count = min(int(cell_counts[hash]), max_cell_agents);
			for (int slot = 0; slot < count; slot++) {
				int j = int(cell_agents[hash * max_cell_agents + slot]);
				if (j == int(i)) continue;
				vec2 op = vec2(pos_x_in[j], pos_y_in[j]);
				uint olayer = type_id[j];
				if ((flying_states[j] != 0) != flying) continue;
				float oradius = type_params[int(olayer) * 9 + 1];
				vec2 off = pos - op;
				float d2 = dot(off, off);
				float min_dist = radius + oradius;
				float max_dist = min_dist * 2.35;
				if (d2 <= 0.01 || d2 > max_dist * max_dist) continue;
				float d = sqrt(d2);
				float t = 1.0 - d / max_dist;
				sep += off / d * t * t * 95.0;
				sep_count++;
				if (sep_count >= 10) break;
			}
			if (sep_count >= 10) break;
		}
		if (sep_count >= 10) break;
	}
	desired += sep;

	ivec2 c = world_to_cell(pos);
	vec2 wall = vec2(0.0);
	for (int k = 0; k < 4 && !flying; k++) {
		ivec2 dir = ivec2(0, 0);
		if (k == 0) dir = ivec2(1, 0);
		else if (k == 1) dir = ivec2(-1, 0);
		else if (k == 2) dir = ivec2(0, 1);
		else dir = ivec2(0, -1);
		ivec2 nc = c + dir;
		if (blocked(layer, nc)) {
			vec2 away = cell_to_world(c) - cell_to_world(nc);
			float la = length(away);
			if (la > 0.001) wall += away / la * 48.0;
		}
	}
	desired += wall;

	if (length(vel) < speed * 0.08 && sep_count > 4) {
		vec2 base = (length(desired) > 0.001) ? normalize(desired) : vec2(1.0, 0.0);
		float sign_v = (rand01(frame_seed / 16u + i) > 0.5) ? 1.0 : -1.0;
		desired += vec2(-base.y, base.x) * sign_v * 34.0;
	}

	bool attacking = target_states[chosen_target] > 0.5
		&& dot(target - pos, target - pos) <= attack_range * attack_range;

	float ld = length(desired);
	if (ld > speed) desired = desired / ld * speed;
	vel = attacking ? vec2(0.0) : mix(vel, desired, clamp(dt * 8.0, 0.0, 1.0));
	float lv = length(vel);
	if (lv > speed) vel = vel / lv * speed;

	vec2 next_pos = pos + vel * dt;
	ivec2 next_c = world_to_cell(next_pos);
	int destructible_hit = (!flying && !attacking && can_destroy_obstacles > 0.5 && silence_time <= 0.0)
		? find_destructible_hit(next_c, pos, next_pos - pos)
		: -1;
	if (destructible_hit >= 0) {
		uint applied_damage = uint(max(obstacle_damage * dt * 1000.0, 1.0));
		atomicAdd(destructible_damage_accum[destructible_hit], applied_damage);
		next_pos = pos;
		vel *= 0.18;
	} else if (!flying && blocked(layer, next_c)) {
		ivec2 cx = ivec2(next_c.x, c.y);
		ivec2 cy = ivec2(c.x, next_c.y);
		if (!blocked(layer, cx)) {
			next_pos = cell_to_world(cx);
			vel.y *= 0.1;
		} else if (!blocked(layer, cy)) {
			next_pos = cell_to_world(cy);
			vel.x *= 0.1;
		} else {
			next_pos = pos;
			vel *= 0.25;
		}
	}

	if (!attacking && distance(next_pos, target) <= 18.0 + radius) {
		vel = vec2(0.0);
	}

	pos_x_out[i] = next_pos.x;
	pos_y_out[i] = next_pos.y;
	vel_x_out[i] = vel.x;
	vel_y_out[i] = vel.y;
}
