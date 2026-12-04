// Port of mGBA's LCD shader (res/shaders/lcd.shader/lcd.fs).
//
// Copyright (C) 2017 Dominus Iniquitatis - zerosaiko@gmail.com
//
// Permission is hereby granted, free of charge, to any person obtaining a copy
// of this software and associated documentation files (the "Software"), to deal
// in the Software without restriction, including without limitation the rights
// to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
// copies of the Software, and to permit persons to whom the Software is
// furnished to do so, subject to the following conditions:
// The above copyright notice and this permission notice shall be included in
// all copies or substantial portions of the Software.
// THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
// IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
// FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
// AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
// LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
// OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN
// THE SOFTWARE.

shader_type canvas_item;

uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_nearest;
uniform vec2 base_size = vec2(320.0, 180.0);
uniform float bound_brightness : hint_range(0.0, 1.0) = 0.9;

const float GRID_DIVISIONS = 3.0;

void fragment() {
	vec4 color = texture(screen_texture, SCREEN_UV);
	if (int(mod(UV.x * base_size.x * GRID_DIVISIONS, GRID_DIVISIONS)) == 0
			|| int(mod(UV.y * base_size.y * GRID_DIVISIONS, GRID_DIVISIONS)) == 0) {
		color.rgb *= bound_brightness;
	}
	COLOR = color;
}
