#[compute]
#version 450

layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;

layout(set = 0, binding = 0, std430) restrict readonly buffer B0 { float pos_x[]; };
layout(set = 0, binding = 1, std430) restrict readonly buffer B1 { float pos_y[]; };
layout(set = 0, binding = 2, std430) restrict readonly buffer B2 { uint type_id[]; };
layout(set = 0, binding = 3, std430) restrict readonly buffer B3 { float type_params[]; };
layout(set = 0, binding = 4, std430) restrict readonly buffer B4 { float type_colors[]; };
layout(set = 0, binding = 5, std430) restrict writeonly buffer B5 { float mm_out[]; };

layout(push_constant, std430) uniform Params {
	int agent_count;
	int type_count;
	int highlight_active;
	int _pad1;
	float highlight_x;
	float highlight_y;
	float highlight_radius;
	float _pad2;
};

void main() {
	uint i = gl_GlobalInvocationID.x;
	if (int(i) >= agent_count) return;

	uint layer = min(type_id[i], uint(max(type_count - 1, 0)));
	int type_base = int(layer) * 9;
	float radius = max(type_params[type_base + 1], 1.0);
	float scale = radius * 2.0 / 64.0;
	uint color_base = layer * 4u;
	uint off = i * 12u;
	vec4 color = vec4(
		type_colors[color_base],
		type_colors[color_base + 1u],
		type_colors[color_base + 2u],
		type_colors[color_base + 3u]
	);
	if (highlight_active != 0) {
		vec2 to_center = vec2(pos_x[i] - highlight_x, pos_y[i] - highlight_y);
		if (dot(to_center, to_center) <= highlight_radius * highlight_radius) {
			color.rgb = mix(color.rgb, vec3(1.0, 0.18, 0.08), 0.82);
			color.a = 1.0;
		}
	}

	mm_out[off]      = scale;
	mm_out[off + 1u] = 0.0;
	mm_out[off + 2u] = 0.0;
	mm_out[off + 3u] = pos_x[i];
	mm_out[off + 4u] = 0.0;
	mm_out[off + 5u] = scale;
	mm_out[off + 6u] = 0.0;
	mm_out[off + 7u] = pos_y[i];
	mm_out[off + 8u] = color.r;
	mm_out[off + 9u] = color.g;
	mm_out[off + 10u] = color.b;
	mm_out[off + 11u] = color.a;
}
