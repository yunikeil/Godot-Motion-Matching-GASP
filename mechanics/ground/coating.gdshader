shader_type spatial;
render_mode blend_mix, depth_draw_never;
uniform bool mud;
uniform vec4 anchors[12];
uniform sampler2D grain : filter_linear_mipmap, repeat_enable;
varying float cover;
void vertex() {
	vec3 pos = (MODEL_MATRIX*vec4(VERTEX,1.)).xyz;
	cover = 0.;
	for(int i=0;i<12;i++){
		float strength = anchors[i].w;
		float radius = i<4 ? .215 : .265;
		cover = max(cover,strength*(1.-smoothstep(.08,radius,length(pos-anchors[i].xyz))));
	}
}
void fragment() {
	float clumps = texture(grain,UV*3.1).r;
	float powder = texture(grain,UV*9.7).r;
	float mask = smoothstep(.41,.69,cover*.64+clumps*.51+powder*.22);
	ALBEDO = mud ? vec3(.093,.047,.018)*(.6+powder) : vec3(.79,.87,.98)*(.75+.25*powder);
	ROUGHNESS = mud ? .33 : .87;
	ALPHA = mask*min(1.,cover*3.);
}