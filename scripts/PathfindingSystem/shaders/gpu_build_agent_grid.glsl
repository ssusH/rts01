#[compute]
#version 450

layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;

layout(set = 0, binding = 0, std430) restrict readonly buffer B0 { float pos_x[]; };
layout(set = 0, binding = 1, std430) restrict readonly buffer B1 { float pos_y[]; };
layout(set = 0, binding = 2, std430) restrict buffer B2 { uint cell_counts[]; };
layout(set = 0, binding = 3, std430) restrict writeonly buffer B3 { uint cell_agents[]; };

layout(push_constant, std430) uniform Params {
	int agent_count;
	int grid_w;
	int grid_h;
	int max_cell_agents;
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

	ivec2 c = world_to_cell(vec2(pos_x[i], pos_y[i]));
	if (c.x < 0 || c.y < 0 || c.x >= grid_w || c.y >= grid_h) return;

	uint cell_index = uint(c.y * grid_w + c.x);
	uint slot = atomicAdd(cell_counts[cell_index], 1u);
	if (slot >= uint(max_cell_agents)) return;
	cell_agents[cell_index * uint(max_cell_agents) + slot] = i;
}
