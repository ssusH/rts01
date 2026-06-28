#[compute]
#version 450

layout(local_size_x = 64, local_size_y = 1, local_size_z = 1) in;

layout(set = 0, binding = 0, std430) restrict writeonly buffer B0 { uint cell_counts[]; };

layout(push_constant, std430) uniform Params {
	int cell_count;
	int _pad0;
	int _pad1;
	int _pad2;
};

void main() {
	uint i = gl_GlobalInvocationID.x;
	if (int(i) >= cell_count) return;
	cell_counts[i] = 0u;
}
