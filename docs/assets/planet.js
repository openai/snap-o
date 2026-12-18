// Keep the sky and the fallback in CSS. Only the visible cap needs a drawing buffer.
(() => {
  const sky = document.querySelector(".hero-sky");
  if (!sky) return;
  if (!window.IntersectionObserver || !window.ResizeObserver) {
    sky.classList.add("is-still");
    return;
  }

  const motion = matchMedia("(prefers-reduced-motion: reduce)");
  const canvas = document.createElement("canvas");
  const vertex = `#version 300 es
    uniform vec4 crop;
    out vec2 art;
    void main() {
      vec2 uv = vec2((gl_VertexID << 1) & 2, gl_VertexID & 2);
      art = crop.xy + uv * crop.zw;
      gl_Position = vec4((uv * 2.0 - 1.0) * vec2(1, -1), 0, 1);
    }
  `;
  const fragment = `#version 300 es
    precision highp float;
    uniform highp sampler3D field;
    uniform float seconds;
    in vec2 art;
    out vec4 pixel;
    const float TAU = 6.28318531;

    mat2 turn(float a) {
      float c = cos(a), s = sin(a);
      return mat2(c, s, -s, c);
    }

    // Tilt the cloud bands to follow the horizon.
    vec2 lonLat(vec3 normal) {
      normal.xy = turn(0.15708) * normal.xy;
      normal.yz = turn(0.43633) * normal.yz;
      return vec2(atan(normal.x, normal.z), asin(normal.y));
    }

    vec3 onSphere(vec2 ll) {
      return vec3(sin(ll.x) * cos(ll.y), sin(ll.y), cos(ll.x) * cos(ll.y));
    }

    // Bend only broad cloud bands. Fine wisps affect light, never the outline.
    vec2 softField(vec3 p) {
      vec3 cell = p - 0.5;
      vec3 q = floor(cell) + smoothstep(0.0, 1.0, fract(cell)) + 0.5;
      return texture(field, q / 64.0).rg - 0.5;
    }
    vec2 layers(vec3 p) {
      return 0.72 * softField(p) + 0.22 * softField(2.07 * p + 17.3)
           + 0.06 * softField(4.21 * p + 8.6);
    }

    // Keep each spiral's shape fixed in the rotating air. Its texture flows along the arms.
    vec2 spiral(vec2 ll, vec2 eye, float count, vec2 radius, float spin, inout vec4 stream) {
      float period = TAU / count;
      vec2 d = ll - eye;
      float band = floor(d.x / period + 0.5);
      d.x -= period * band;
      vec2 q = d / radius;
      float r2 = dot(q, q);
      if (r2 >= 5.8) return ll;
      float edge = 1.0 - smoothstep(2.2, 5.8, r2);
      float a = spin * edge * exp(-r2 * 1.13);
      vec2 arm = turn(a) * q;

      // Backtrace in log-radius. Equal phase moves inwards, whichever way the arm curls.
      float weight = (1.0 - smoothstep(0.36, 2.32, r2)) * smoothstep(0.003, 0.096, r2);
      float lane = 0.5 * log(r2 + 0.09);
      vec2 heading = arm * inversesqrt(r2 + 0.09);
      float phase = eye.x * 29.0 + 6.0 * sin(band * period);
      stream += vec4(heading * 1.6, 2.4 * lane + phase, 1.0) * weight;
      return ll + (turn(a * 0.91) * q - q) * radius;
    }

    // Let detail follow the long curved bands. It contributes light, not sharp bends.
    vec2 detailField(vec3 p) {
      return 0.57 * softField(p) + 0.28 * softField(p * 2.07 + 17.3)
        + 0.105 * softField(p * 4.21 + 8.6) + 0.045 * softField(p * 8.67 + 31.1);
    }

    void main() {
      // Artwork coordinates stay locked to the original 1891 × 832 cover crop.
      vec2 xy = (vec2(art.x, -art.y) - vec2(1625.0, -2295.0)) / 1865.0;
      float r2 = dot(xy, xy);
      float depth = (1.0 - sqrt(r2)) * 1865.0;
      float aa = max(fwidth(depth), 0.6);
      if (depth < -155.0) {
        pixel = vec4(0.0);
        return;
      }
      float sunX = (art.x - 1070.0) / 184.0;
      float sun = exp(-sunX * sunX);
      float glint = exp(-sunX * sunX * 11.0);
      vec3 rim = mix(vec3(0.27, 0.81, 0.96), vec3(1.0, 0.59, 0.28), sun);
      float haze = 0.36 * exp(min(depth, 0.0) / 10.0) + 0.46 * exp(min(depth, 0.0) / 2.1);
      haze *= smoothstep(-38.0, -21.0, depth);
      float height = -min(0.0, depth);
      float halo = 1.320 * exp(-height / 36.0 - 1.15 * sunX * sunX);
      halo *= smoothstep(-155.0, -116.0, depth);
      haze = min(1.0, haze + 0.54 * halo);
      rim += vec3(0.09, 0.14, 0.21) * glint * exp(-height / 11.0);
      if (depth < -aa) {
        pixel = vec4(rim * haze, haze);
        return;
      }

      float z = sqrt(max(0.0, 1.0 - r2));
      vec2 ground = lonLat(vec3(xy, z));
      // Intersect a higher cloud shell separately, so its foreshortening differs near the limb.
      vec2 air = lonLat(vec3(xy, sqrt(max(0.0, 1.003 - r2))) / sqrt(1.003));
      float rotation = seconds * (TAU / 1120.0);
      float weather = seconds * 0.125;
      ground.x += rotation;
      air.x += rotation * 1.08 + 0.0035 * sin(air.y * 19.0 + weather * 0.048);

      vec2 ocean = layers(onSphere(ground) * vec3(7.0, 38.0, 7.0));
      vec2 wind = softField(onSphere(air) * 7.8 + vec3(0.0, 0.0, weather * 0.011));
      air += wind * vec2(0.012, 0.009);
      vec4 stream = vec4(0.0);
      // A single curl crosses the near hemisphere. The rest is long, quiet cloud cover.
      air = spiral(air, vec2(0.125, 0.216), 1.0, vec2(0.181, 0.143), 4.12, stream);
      vec2 eddy = vec2(0.0);
      if (stream.w > 0.0) {
        vec3 track = stream.xyz / max(0.001, stream.w);
        eddy = detailField(track + vec3(21.6, 3.1, 28.4 + 0.435 * weather));
      }

      vec3 globe = onSphere(air);
      vec2 wisps = detailField(globe * vec3(36.0, 72.0, 36.0) + vec3(10.0, 6.0, -weather * 0.045));
      vec2 currents = layers(globe * vec3(6.0, 10.0, 6.0) + 24.7);
      vec3 flow = globe * vec3(6.7, 35.0, 6.7);
      flow.y += 1.95 * currents.x + 0.45 * currents.y + 0.38 * sin(air.x * 11.0 + weather * 0.055);
      vec2 folds = detailField(flow);
      vec2 cirrus = detailField(flow * vec3(3.2, 4.0, 3.2) + folds.x * 1.1 + 3.1);
      float belt = sin(flow.y * 0.88 + 2.1 * currents.y);
      float vapor = 0.435 + folds.x * 0.78 + cirrus.y * 0.12 + currents.y * 0.32 + belt * 0.074 + wisps.x * 0.08;
      float drift = min(1.0, stream.w) * 0.87;
      float streamer = 0.458 + 0.94 * eddy.x + 0.17 * eddy.y + 0.23 * folds.x
                     + 0.134 * cirrus.y + 0.20 * currents.y + 0.062 * belt + 0.04 * wisps.x;
      vapor = mix(vapor, streamer, drift);
      float crest = max(0.0, vapor);
      float silk = smoothstep(0.46, 0.85, vapor + 0.155 * cirrus.x + 0.075 * wisps.y);
      float cloud = 0.76 * crest * crest + 0.28 * silk;
      // Grazing sunlight catches the sloped, windward edges of high cloud banks.
      float leeward = softField(flow + vec3(0.03, -0.43, -0.02)).r;
      float relief = mix(folds.x - leeward + 0.22 * cirrus.x, 0.5 * eddy.y + 0.18 * eddy.x + 0.14 * cirrus.y, 0.8 * drift);
      float filament = smoothstep(0.02, 0.36, relief) * smoothstep(0.42, 0.85, vapor + 0.08 * wisps.y);
      float shade = smoothstep(0.05, 0.30, -relief);

      // The sunrise stays in world space while the ocean and weather turn beneath it.
      float h = max(0.0, depth) * 0.213;
      float limbDepth = max(0.0, depth);
      float daylight = exp(-h / 235.0);
      float scattering = exp(-limbDepth / 39.0);
      float dawn = exp(-sunX * sunX * 0.59 - h / 83.0);
      vec3 deep = vec3(0.004, 0.064, 0.121);
      vec3 teal = vec3(0.0, 0.35, 0.385);
      vec3 color = deep + teal * daylight * (0.81 + 0.67 * ocean.x + 0.36 * ocean.y + 0.12 * belt);
      vec3 cloudLight = mix(vec3(0.50, 0.565, 0.495), vec3(1.0, 0.605, 0.325), min(1.0, 1.8 * dawn));
      color += cloudLight * cloud * (1.22 * daylight + 0.11 + 0.62 * dawn);
      color *= 1.0 - 0.20 * shade;
      color += vec3(1.0, 0.79, 0.50) * filament * (0.37 + 0.98 * dawn) * daylight;
      color += vec3(0.04, 0.20, 0.19) * scattering;
      color += vec3(0.88, 0.30, 0.11) * (sun * exp(-limbDepth / 54.0) + glint * exp(-limbDepth / 25.0));
      color += rim * (0.35 * exp(-limbDepth / 5.0) + 0.37 * exp(-limbDepth / 1.65));
      color += vec3(0.33, 0.15, 0.095) * exp(-sunX * sunX * 0.16 - limbDepth / 14.0);
      // Preserve the amber tint instead of clipping bright clouds to white.
      vec3 excess = max(color - 0.78, 0.0);
      color = min(color, vec3(0.78)) + excess / (1.0 + 4.3 * excess);
      color += vec3(0.21, 0.18, 0.115) * (glint * exp(-limbDepth / 8.0) + exp(-limbDepth / 1.8));
      color *= 1.0 - 0.79 * smoothstep(194.0, 408.0, h);
      float rimGlow = exp(-limbDepth / 18.0);
      color *= mix(vec3(0.75, 0.88, 0.98), vec3(1.0), rimGlow);
      color += vec3(0.12, 0.23, 0.27) * rimGlow;
      color = mix(color, vec3(1.0, 0.63, 0.36), 0.42 * sun * exp(-limbDepth / 37.0));
      color += vec3(0.3, 0.3, 0.27) * glint * exp(-limbDepth / 8.0);
      float edge = smoothstep(-aa * 0.55, aa * 0.55, depth);
      // Keep bright highlights premultiplied at the subpixel edge.
      pixel = mix(vec4(rim * haze, haze), vec4(clamp(color, 0.0, 1.0), 1.0), edge);
    }
  `;

  let gl, program, time, crop;
  let frame = 0, last = 0, due = 0, elapsed = 0;
  let active = false, offscreen = true, resized = true;
  let unavailable = false;
  const interval = 1000 / 30;
  const fullBudget = 560000, lowBudget = 210000;
  let budget = fullBudget, lateFrames = 0, recoverAt = 0;

  function prepare() {
    gl = canvas.getContext("webgl2", {
      alpha: true, antialias: false, depth: false, stencil: false, powerPreference: "low-power"
    });
    if (!gl) return false;
    program = gl.createProgram();
    for (const [kind, source] of [[gl.VERTEX_SHADER, vertex], [gl.FRAGMENT_SHADER, fragment]]) {
      const shader = gl.createShader(kind);
      gl.shaderSource(shader, source);
      gl.compileShader(shader);
      gl.attachShader(program, shader);
      gl.deleteShader(shader);
    }
    gl.linkProgram(program);
    if (!gl.getProgramParameter(program, gl.LINK_STATUS)) {
      console.warn("Planet shader unavailable", gl.getProgramInfoLog(program));
      gl.deleteProgram(program);
      return false;
    }
    gl.useProgram(program);
    crop = gl.getUniformLocation(program, "crop");
    time = gl.getUniformLocation(program, "seconds");

    // Seed the noise once. There is no moving image or video texture.
    const bytes = new Uint8Array(64 * 64 * 64 * 2);
    let seed = 174;
    for (let i = 0; i < bytes.length; i++) {
      seed = (Math.imul(1664525, seed) + 1013904223) >>> 0;
      bytes[i] = seed >>> 24;
    }
    const volume = gl.createTexture();
    gl.bindTexture(gl.TEXTURE_3D, volume);
    gl.texImage3D(gl.TEXTURE_3D, 0, gl.RG8, 64, 64, 64, 0, gl.RG, gl.UNSIGNED_BYTE, bytes);
    gl.generateMipmap(gl.TEXTURE_3D);
    gl.texParameteri(gl.TEXTURE_3D, gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR);
    return true;
  }

  function resize() {
    const {width, height} = sky.getBoundingClientRect();
    const globe = sky.querySelector(".planet-frame").getBoundingClientRect();
    const scale = globe.width / (2 * 1865);
    const x = globe.left + globe.width / 2 - 1625 * scale;
    const y = globe.top - 430 * scale;
    const left = Math.max(0, Math.floor(globe.left - 165 * scale));
    const top = Math.max(0, Math.floor(globe.top - 165 * scale));
    const w = Math.max(1, width - left), h = Math.max(1, height - top);
    const dpr = Math.min(devicePixelRatio, 1.5, Math.sqrt(budget / (w * h)));
    canvas.style.width = w + "px";
    canvas.style.height = h + "px";
    canvas.width = Math.round(w * dpr);
    canvas.height = Math.round(h * dpr);
    gl.viewport(0, 0, canvas.width, canvas.height);
    gl.uniform4f(crop, (left - x) / scale, (top - y) / scale, w / scale, h / scale);
    resized = false;
  }

  function draw(now) {
    frame = 0;
    if (!active) return;
    if (resized || now >= due - 0.75) {
      // Give the foreground room when several frames in a row miss their deadline.
      if (last && now - last > 55) {
        recoverAt = now + 1300;
        if (++lateFrames === 3 && budget === fullBudget && canvas.width * canvas.height > lowBudget) {
          budget = lowBudget;
          resized = true;
        }
      } else {
        lateFrames = 0;
        if (budget === lowBudget && now >= recoverAt) {
          budget = fullBudget;
          resized = true;
        }
      }
      if (resized) resize();
      if (last) elapsed += Math.min(now - last, 100) / 1000;
      // Keep phase across refresh rates without drawing a burst after a slow frame.
      due = due && now - due < interval ? due + interval : now + interval;
      last = now;
      gl.uniform1f(time, elapsed);
      gl.drawArrays(gl.TRIANGLES, 0, 3);
      if (!canvas.isConnected) sky.append(canvas);
    }
    frame = requestAnimationFrame(draw);
  }

  function update() {
    cancelAnimationFrame(frame);
    frame = last = due = lateFrames = 0;
    const still = unavailable || motion.matches || navigator.connection?.saveData;
    active = !still && !offscreen && !document.hidden;
    if (active && !gl) {
      try {
        unavailable = !prepare();
      } catch {
        unavailable = true;
      }
      if (unavailable) active = false;
    }
    canvas.hidden = Boolean(still || unavailable);
    sky.classList.toggle("is-still", canvas.hidden);
    if (active && !gl.isContextLost()) frame = requestAnimationFrame(draw);
  }

  const visibility = new IntersectionObserver(([entry]) => {
    offscreen = !entry.isIntersecting;
    update();
  });
  visibility.observe(sky);
  new ResizeObserver(() => {
    resized = true;
    if (active && !frame) frame = requestAnimationFrame(draw);
  }).observe(sky);
  document.addEventListener("visibilitychange", update);
  motion.addEventListener("change", update);
  navigator.connection?.addEventListener?.("change", update);
  canvas.addEventListener("webglcontextlost", (event) => {
    event.preventDefault();
    unavailable = true;
    update();
  });
  canvas.addEventListener("webglcontextrestored", () => {
    gl = null;
    unavailable = false;
    resized = true;
    update();
  });
})();
