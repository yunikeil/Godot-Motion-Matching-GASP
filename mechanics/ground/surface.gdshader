shader_type spatial;
render_mode cull_back;
uniform int band = 0;
uniform bool mud;
uniform sampler2D fine_map : filter_linear, repeat_disable;
uniform sampler2D medium_map : filter_linear, repeat_disable;
uniform sampler2D grain : filter_linear_mipmap, repeat_enable;
uniform vec2 center;
uniform vec4 rings[8];
varying vec2 world_xz;

float edge(vec2 p) {
	return max(abs(p.x),abs(p.y));
}
vec2 contact(vec2 p) {
	float r = edge(p);
	vec2 m = textureLod(medium_map,p/20.0+0.5,0.0).rg;
	if (r < 3.125) {
		vec2 f = textureLod(fine_map,p/6.25+0.5,0.0).rg;
		m = mix(f,m,smoothstep(2.65,3.125,r));
	}
	return m*(1.0-smoothstep(9.3,10.,r));
}
float relief(vec2 marks) {
	return (mud ? 0.024 : 0.043)*(marks.g*(1.0-marks.r)*0.38-marks.r);
}
float height_at(vec2 p) {
	float dunes = textureLod(grain,(p+center)*0.13,0.0).r-0.5;
	return relief(contact(p))+(mud ? 0.008 : 0.020)*dunes*(1.0-smoothstep(9.3,10.0,edge(p)));
}
void vertex() {
	world_xz = (MODEL_MATRIX*vec4(VERTEX,1.0)).xz;
	if (band<2) {
		vec2 p = world_xz-center;
		if (band==0 && edge(p)>3.1249) {
			// Match the exact straight edge between adjacent coarse vertices.
			vec2 grid = p*(256./20.);
			VERTEX.y += mix(height_at(floor(grid)*(20./256.)),height_at(ceil(grid)*(20./256.)),edge(fract(grid)));
		} else {
			VERTEX.y += height_at(p);
		}
	}
}
void fragment() {
	vec2 p = world_xz-center;
	float r = edge(p);
	vec2 mark = vec2(0.);
	vec2 slope = vec2(0.);
	if (band < 2) {
		mark = contact(p);
		float s = mix(.014,.047,smoothstep(2.65,3.125,r));
		vec2 e = vec2(s,0.);
		slope = vec2(relief(contact(p-e.xy))-relief(contact(p+e.xy)),
				relief(contact(p-e.yx))-relief(contact(p+e.yx)))/(2.*s);
	}
	float grainy = texture(grain,world_xz*1.7).r;
	float noise = texture(grain,world_xz*.18).r;
	float region = texture(grain,world_xz*.042).r;
	float depth = mark.r;
	float rim = mark.g*(1.-depth);
	float micro = grainy*.65+noise*.35;
	if (mud) {
		float wet = smoothstep(.47,.63,region*.61+noise*.32+grainy*.07+depth*.32);
		vec3 soil = mix(vec3(.051,.024,.015),vec3(.195,.109,.052),micro);
		ALBEDO = soil*(.85+.28*noise+.23*rim)*(1.-.53*wet)*(1.-.42*depth);
		ROUGHNESS = mix(.82,.14,wet);
		SPECULAR = mix(.29,.62,wet);
		slope *= 1.-.66*wet;
		if (band<2) {
			for(int i=0;i<8;i++) {
				vec2 delta = world_xz-rings[i].xy;
				float d = length(delta);
				float phase = d-rings[i].z*.58;
				float envelope = max(0.,1.-abs(phase)*5.5)*rings[i].w;
				slope += delta/max(.01,d)*sin(phase*82.)*envelope*.48*(.4+wet);
			}
		}
	} else {
		vec3 snow = mix(vec3(.54,.65,.82),vec3(.96,.975,1.),micro*.67+.33*region);
		ALBEDO = snow*(1.+rim*.13)*(1.-depth*vec3(.62,.54,.42));
		ROUGHNESS = .83-.34*depth;
		float gust = texture(grain,world_xz*vec2(.073,.52)-vec2(TIME*.28,0.)).r;
		EMISSION = vec3(.12,.17,.23)*smoothstep(.59,.87,gust)*(1.-depth);
	}
	float fleck = texture(grain,world_xz*6.2).r;
	slope += vec2(grainy-.5,fleck-.5)*(.21-.12*depth);
	NORMAL = normalize((VIEW_MATRIX*vec4(slope.x,1.,slope.y,0.)).xyz);
}