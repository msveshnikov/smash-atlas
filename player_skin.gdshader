shader_type spatial;

// The skinned player bodies (main_player.glb, female_player.glb, made with Tripo and
// rigged there; blender/scripts/finish_tripo_player.py). The skeleton and its clips move
// them; this only paints: the albedo texture, the shop's T-shirt and jeans colours,
// and the remote-player tint.
//
// UV2.x carries each vertex's height in the rest pose (metres), so the shirt and jeans
// are still found by height once the bones have moved the mesh.

uniform sampler2D albedo_texture : source_color, filter_linear_mipmap, repeat_enable;
uniform vec4 albedo_color : source_color = vec4(1.0);
uniform float roughness : hint_range(0.0, 1.0) = 0.8;

// Shop looks (game_state.gd): the T-shirt (the dark cloth between the waist and the
// neck) and the jeans (the blue cloth below the waist) repainted; alpha 0 = as painted.
uniform vec4 shirt_tint : source_color = vec4(0.0);
uniform vec4 pants_tint : source_color = vec4(0.0);
uniform float waist_height = 0.95;
uniform float neck_height = 1.56;

varying float rest_y;

void vertex() {
	rest_y = UV2.x;
}

void fragment() {
	vec4 tex = texture(albedo_texture, UV) * albedo_color;
	vec3 c = tex.rgb;
	float luma = dot(c, vec3(0.2126, 0.7152, 0.0722));
	// T-shirt: dark, above the waist; the print on it stays.
	float top = smoothstep(waist_height - 0.04, waist_height + 0.02, rest_y) * (1.0 - smoothstep(neck_height - 0.03, neck_height + 0.01, rest_y));
	float dark = 1.0 - smoothstep(0.1, 0.22, max(c.r, max(c.g, c.b)));
	dark *= 1.0 - smoothstep(0.012, 0.025, c.r - c.b); // neutral black, not dark brown hair
	vec3 shirt = shirt_tint.rgb * (0.5 + luma * 6.0);
	c = mix(c, shirt, top * dark * shirt_tint.a);
	// Jeans: bluer than red or green, below the waist (not the shoes).
	float bottom = (1.0 - smoothstep(waist_height - 0.02, waist_height + 0.04, rest_y)) * smoothstep(0.1, 0.14, rest_y);
	float blue = smoothstep(0.0, 0.035, c.b - max(c.r, c.g * 0.85));
	vec3 pants = pants_tint.rgb * (0.35 + luma * 6.0);
	c = mix(c, pants, bottom * blue * pants_tint.a);
	ALBEDO = c;
	ROUGHNESS = roughness;
	METALLIC = 0.0;
}
