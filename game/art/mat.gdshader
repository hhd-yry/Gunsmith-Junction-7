shader_type spatial;

// 垫板上的两级网格。按屏幕导数柔化远处线条，避免缩放时闪烁。
float ruling(vec2 p) {
	vec2 span = max(fwidth(p), vec2(0.001));
	vec2 line = abs(fract(p - 0.5) - 0.5) / span;
	return 1.0 - smoothstep(0.0, 0.85, min(line.x, line.y));
}

void fragment() {
	vec2 cell = UV * vec2(40.0, 20.0);
	float minor = ruling(cell);
	float major = ruling(cell * 0.2);
	float edge = smoothstep(0.5, 9.0, min(cell.y, 20.0-cell.y));
	vec3 base = mix(vec3(0.025,0.047,0.048), vec3(0.046,0.078,0.076), edge);
	ALBEDO = base + vec3(0.015,0.024,0.023) * (minor * 0.75 + major * 1.3);
	ROUGHNESS = 0.92;
}
