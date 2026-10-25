shader_type canvas_item;

uniform vec2 image_size = vec2(489.0,480.0);
uniform float radius_px = 24.0;

void fragment() {
	vec2 half_size = image_size * 0.5;
	float radius = min(radius_px,min(half_size.x,half_size.y));
	vec2 q = abs(UV * image_size-half_size)-(half_size-vec2(radius));
	float distance_to_edge = length(max(q,vec2(0.0)))+min(max(q.x,q.y),0.0)-radius;
	float antialias = max(fwidth(distance_to_edge),0.75);
	COLOR.a *= 1.0-smoothstep(-antialias,antialias,distance_to_edge);
}
