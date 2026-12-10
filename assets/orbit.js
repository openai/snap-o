const mascot = document.querySelector(".robot-flight");
const reducedMotion = matchMedia("(prefers-reduced-motion: reduce)");
const radians = (degrees) => degrees * Math.PI / 180;
const flipTime = 900;
const flipWaveStart = flipTime - 200;

// Keep the poster in place until the first fully shaded frame.
if (mascot && window.IntersectionObserver && window.ResizeObserver && window.DecompressionStream) {
  let onScreen = false;
  let started = false;
  let player;

  function update() {
    const still = reducedMotion.matches || navigator.connection?.saveData;
    const active = onScreen && !document.hidden && !still;
    if (player) {
      player.update(active, still);
    } else if (active && !started) {
      started = true;
      start().then((result) => {
        player = result;
        update();
      }).catch(() => {
        player = null;
        usePoster();
      });
    }
  }

  new IntersectionObserver(([entry]) => {
    onScreen = entry.isIntersecting;
    update();
  }).observe(mascot);
  document.addEventListener("visibilitychange", update);
  reducedMotion.addEventListener("change", update);
  navigator.connection?.addEventListener?.("change", update);
}

function usePoster() {
  mascot.classList.remove("in-orbit");
  mascot.disabled = true;
}

function yieldToPage() {
  return globalThis.scheduler?.yield?.() ?? new Promise((resolve) => setTimeout(resolve, 0));
}

async function loadModel() {
  const response = await fetch(new URL("./scene/snap-o.glb.gz?v=caf2d5705a09d1b0", import.meta.url));
  if (!response.ok) throw new Error("Cannot load Snap-O");
  // Some hosts already serve .gz files with Content-Encoding: gzip.
  if (response.headers.get("Content-Encoding") === "gzip") return response.arrayBuffer();
  const stream = response.body.pipeThrough(new DecompressionStream("gzip"));
  return new Response(stream).arrayBuffer();
}

async function start() {
  const canvas = document.createElement("canvas");
  canvas.setAttribute("aria-hidden", "true");
  const context = canvas.getContext("webgl2", { alpha: true, antialias: true, powerPreference: "low-power" });
  if (!context) return;

  const [THREE, model, pose] = await Promise.all([
    import("./scene/renderer.mjs?v=2419e21ad7b41590"),
    loadModel(),
    fetch(new URL("./scene/pose.json?v=97f1ae44ad22535d", import.meta.url)).then((response) => response.json()),
  ]);
  await yieldToPage();
  const gltf = await new THREE.GLTFLoader().parseAsync(model, "");
  const robot = gltf.scene;
  const contact = await gltf.parser.getDependency("bufferView", robot.userData.contactView);
  await yieldToPage();
  THREE.buildProceduralParts(robot);
  await yieldToPage();
  const joints = poseRobot(THREE, robot, pose, new Uint8Array(contact));
  await yieldToPage();
  combineParts(THREE, robot);
  const rig = new THREE.Group();
  rig.add(robot);
  const scene = new THREE.Scene();
  scene.add(rig);
  const camera = new THREE.PerspectiveCamera(21, 1, 1, 64);
  camera.position.set(11.4, 4.1, 18);
  camera.lookAt(0, 0, 0);
  camera.position.setLength(pose.distance);
  await yieldToPage();

  const renderer = new THREE.WebGLRenderer({ canvas, context, alpha: true, antialias: true });
  // A failed shader must leave the poster visible, even if the context is valid.
  renderer.debug.onShaderError = () => { throw new Error("Cannot shade Snap-O"); };
  renderer.toneMapping = THREE.NeutralToneMapping;
  renderer.toneMappingExposure = 1.17;
  renderer.shadowMap.enabled = true;
  renderer.shadowMap.type = THREE.PCFShadowMap;
  await yieldToPage();
  lightScene(THREE, renderer, scene);
  await yieldToPage();
  if (renderer.extensions.has("KHR_parallel_shader_compile")) {
    await renderer.compileAsync(scene, camera);
  } else {
    renderer.compile(scene, camera);
  }
  await yieldToPage();
  if (context.isContextLost()) return;
  return animate(THREE, renderer, scene, camera, rig, joints, pose);
}

function poseRobot(THREE, robot, pose, visibility) {
  robot.position.fromArray(pose.translation);
  const joints = new Map();
  const offset = (x, y, z) => new THREE.Quaternion().setFromEuler(
    new THREE.Euler(radians(x), radians(y), radians(z)),
  );
  // Point the eyes toward the viewer while the face stays in three-quarter view.
  // Turn each highlight with its pupil around the curvature of the display.
  const eyePivot = new THREE.Vector3(0, -0.30, -1.1);
  const gaze = { L: offset(-0.06, 0.62, 0), R: offset(-0.06, 0.47, 0) };

  // The head vertices are farther apart than the shadow around the visor.
  function shadeVisorContact(shader) {
    shader.vertexShader = "varying vec3 vHead;\n" + shader.vertexShader.replace(
      "#include <begin_vertex>", "#include <begin_vertex>\nvHead = position;"
    );
    shader.fragmentShader = "varying vec3 vHead;\n" + shader.fragmentShader.replace("#include <color_fragment>", `
      vec3 contact = vec3(1.0);
      #ifdef USE_COLOR
        contact = vColor.rgb;
      #endif
      if (vHead.z > 0.0) {
        // Match the bowed superellipse of the outer frame in head-local units.
        vec2 radius = vec2(1.062, 0.418);
        float x = vHead.x / radius.x;
        float y = (vHead.y - 0.26 + 0.105 * x * x) / radius.y;
        vec2 p = abs(vec2(x, y));
        vec2 power = pow(p, vec2(2.1));
        float gradient = max(0.001, 3.1 * length(power / radius));
        float gap = (dot(p, power) - 1.0) / gradient;
        float shade = mix(0.48, 0.22, smoothstep(-0.1, 0.4, vHead.y));
        float shadow = shade * (1.0 - smoothstep(-0.024, 0.078, gap));
        contact = mix(vec3(1.0 - shadow), contact, smoothstep(0.08, 0.125, gap));
      }
      diffuseColor.rgb *= contact;
    `);
  }

  // The badge and torso share local coordinates. Shade the thin seal at pixel resolution.
  function shadeChest(shader, layer) {
    shader.vertexShader = "varying vec3 vBadge;\n" + shader.vertexShader.replace(
      "#include <begin_vertex>", "#include <begin_vertex>\nvBadge = position - vec3(0.0, 2.86, 0.0);"
    );
    shader.fragmentShader = "varying vec3 vBadge;\n" + shader.fragmentShader.replace(
      "#include <color_fragment>", layer
    );
  }

  // Match the rings and blades of the original inlays on one curved surface.
  function shadeAperture(shader) {
    shader.fragmentShader = `
      float badgeEdge(float d, float edge) {
        float aa = max(0.0001, 0.55 * fwidth(d));
        return smoothstep(edge - aa, edge + aa, d);
      }
    ` + shader.fragmentShader;
    shadeChest(shader, `
      vec2 p = vBadge.xy;
      float radius = length(p);
      float hexagon = max(abs(p.x), dot(abs(p), vec2(0.5, 0.8660254)));
      float iris = 1.0 - badgeEdge(hexagon, 0.1741);
      for (int i = 0; i < 6; i++) {
        float seam = badgeEdge(p.x, 0.1535) - badgeEdge(p.x, 0.1758);
        iris = max(iris, seam * badgeEdge(p.y, 0.08));
        p = mat2(0.5, 0.8660254, -0.8660254, 0.5) * p;
      }
      float marking = mix(iris, 1.0, badgeEdge(radius, 0.428))
        - badgeEdge(radius, 0.453) + badgeEdge(radius, 0.485);
      diffuseColor.rgb = mix(diffuseColor.rgb, vec3(0.91, 1.0, 0.96), marking);
      totalEmissiveRadiance += vec3(0.22, 0.29, 0.26) * marking;
    `);
  }

  const partFinishes = new Map([
    ["Badge_|_outer_white_circle", "Aperture"],
    ["Torso", "Chest"],
    ["Head_|_shell_with_display_opening", "Head"],
    ["Visor_|_raised_goggle_housing", "Surround"],
    ["Visor_|_rounded_ivory_lip", "Bezel"],
    ["Visor_|_recessed_inner_walls", "Seal"],
    ["Smile_|_rounded_shell_lip", "Smile edge"],
  ]);
  const finishes = new Map();
  function finish(part) {
    const source = part.material;
    const trim = /antenna.*stem|shoulder_swivel/i.test(part.name);
    const base = source.name.split(" | ")[0];
    const name = partFinishes.get(part.name) ?? (trim ? "Trim" : base === "Visor" ? source.name : base);
    if (finishes.has(name)) return finishes.get(name);
    const material = source.clone();
    function coat(color, metalness, roughness, clearcoat, clearcoatRoughness) {
      material.color.set(color);
      Object.assign(material, { metalness, roughness, clearcoat, clearcoatRoughness });
    }
    switch (name) {
      case "Chest":
      case "Head":
      case "Shell":
        if (name === "Head") {
          material.defines.HEAD_FINISH = 1;
          coat(0xaddb42, 0.12, 0.29, 0.5, 0.18);
          material.specularIntensity = 0.68;
        } else {
          coat(0xadd64b, 0.2, 0.36, 0.28, 0.23);
          material.specularIntensity = 0.7;
        }
        // Three caches the chest and limb shaders separately.
        if (name === "Chest") material.defines.CHEST_FINISH = 1;
        material.onBeforeCompile = (shader) => {
          if (name === "Head") shadeVisorContact(shader);
          if (name === "Chest") shadeChest(shader, `
            #include <color_fragment>
            float seal = 1.0 - smoothstep(0.503, 0.564, length(vBadge.xy));
            if (vBadge.z > 0.0) diffuseColor.rgb *= 1.0 - 0.37 * seal;
          `);
          shader.fragmentShader = shader.fragmentShader.replace("#include <opaque_fragment>", `
            vec3 eye = normalize(vViewPosition);
            float grazing = 1.0 - clamp(dot(normal, eye), 0.0, 1.0);
            float sunrise = smoothstep(-0.2, 0.96, dot(normal.xy, vec2(-0.85, -0.53)));
            float ocean = smoothstep(0.1, 0.86, dot(normal.xy, vec2(0.8, -0.6)));
            float sky = smoothstep(0.26, 0.92, dot(normal.xy, vec2(0.52, 0.85)));
            vec3 rim = vec3(1.6, 0.73, 0.29)*sunrise + vec3(0.13, 0.59, 1.05)*ocean + vec3(0.34, 0.62, 0.9)*sky;
            #ifdef HEAD_FINISH
              vec2 strength = vec2(1.0);
              rim *= contact.g;
            #else
              vec2 strength = vec2(0.47, 0.4);
              #ifdef USE_COLOR
                rim *= vColor.g;
              #endif
            #endif
            float bounce = max(0.0, dot(normal, vec3(-0.31, -0.32, 0.896)));
            float sweep = dot(reflect(-eye, normal), normalize(vec3(-0.63, 0.82, -0.27)));
            outgoingLight += diffuseColor.rgb * vec3(0.32, 0.39, 0.47) * bounce * bounce * strength.x;
            outgoingLight += vec3(0.43, 0.5, 0.57) * smoothstep(0.926, 0.995, sweep) * strength.y;
            rim *= 0.85;
            outgoingLight += rim * (0.46 * grazing * grazing + 0.30 * pow(grazing, 6.0));
            #include <opaque_fragment>
          `);
        };
        break;
      case "Surround":
        coat(0x9fc54b, 0.08, 0.57, 0.02, 0.42);
        material.specularIntensity = 0.16;
        material.emissive.setHex(0x273907);
        break;
      case "Smile edge":
        coat(0x739727, 0, 0.69, 0, 0.48);
        material.specularIntensity = 0;
        material.emissive.setHex(0x253a09);
        break;
      case "Seal":
        coat(0x0b1721, 0.05, 0.68, 0, 0.5);
        material.specularIntensity = 0.1;
        break;
      case "Pupils and mouth":
        material.emissive.setHex(0x030810);
        break;
      case "Mouth":
        material.emissive.setHex(0x140f1c);
        break;
      case "Bezel":
        coat(0xd4e6e5, 0.36, 0.43, 0.08, 0.35);
        material.emissive.setHex(0x626f78);
        break;
      case "Trim":
        coat(0x9aaeb1, 0.82, 0.36, 0.1, 0.2);
        break;
      case "Joints":
        coat(0x22303b, 0.48, 0.36, 0.1, 0.26);
        break;
      case "Aperture":
        coat(0x00916b, 0.16, 0.37, 0.23, 0.22);
        material.emissive.setHex(0x00140d);
        material.onBeforeCompile = shadeAperture;
        break;
      case "Ear inset":
        coat(0x26576a, 0.45, 0.31, 0.39, 0.22);
        material.emissive.setHex(0x071321);
        break;
      case "Display":
        material.emissive.setHex(0xf1fffc);
        material.emissiveIntensity = 2.15;
        break;
      case "Tongue":
        coat(0xe57480, 0, 0.54, 0, 0.4);
        material.emissive.setHex(0x981b36);
        break;
      case "Visor | midnight glass enamel":
        coat(0x020d1d, 0.04, 0.29, 0, 0.18);
        material.specularIntensity = 0.02;
        material.envMapIntensity = 0.29;
        break;
      case "Visor | clear optical cover":
        // A single reflection pass keeps the face clear without a transmission buffer.
        material.transmission = 0;
        material.transparent = true;
        material.depthWrite = false;
        material.onBeforeCompile = (shader) => {
          shader.fragmentShader = shader.fragmentShader.replace("#include <opaque_fragment>", `
            vec3 view = normalize(vViewPosition);
            vec3 r = reflect(-view, normal);
            float edge = pow(1.0 - clamp(dot(normal, view), 0.0, 1.0), 3.0);
            // Filter reflections where the curved edge gets narrower than a pixel.
            float detail = 1.0 - smoothstep(0.07, 0.32, length(fwidth(r)));
            float upper = smoothstep(0.33, 0.91, r.y - 0.17 * r.x);
            float height = r.y - 0.20 * r.x - 0.18 * r.z;
            float arc = smoothstep(0.6, 0.85, height) * (1.0 - smoothstep(0.85, 1.03, height));
            float glint = dot(r, normalize(vec3(-0.89, 0.49, -0.09)));
            float key = (0.62 * smoothstep(0.957, 0.998, glint) + 0.24 * arc) * detail;
            float horizon = exp(-abs(r.y + 0.14 - 0.044 * r.z) * 10.0) * detail;
            vec3 reflected = mix(vec3(0.32, 0.31, 0.29), vec3(0.05, 0.47, 0.84), smoothstep(-0.92, -0.31, r.x)) * horizon;
            reflected += vec3(0.18, 0.32, 0.55) * upper + vec3(0.76, 0.91, 1.0) * key + vec3(0.16, 0.4, 0.74) * edge;
            gl_FragColor = vec4(reflected, 0.04 + 0.18 * upper + 0.22 * horizon + 0.50 * key + 0.33 * edge);
          `);
        };
        break;
    }
    finishes.set(name, material);
    return material;
  }

  // Baked visibility follows each shaded mesh, including procedural parts.
  const processed = new Set();
  function shade(part) {
    const count = part.geometry.attributes.position.count;
    if (part.name.endsWith("tongue_inside")) {
      // The smile shades the upper edge of the tongue.
      const position = part.geometry.attributes.position;
      const color = position.clone();
      for (let i = 0; i < count; i++) {
        const depth = 1 - position.getY(i) - 0.24 * position.getX(i);
        const lit = THREE.MathUtils.smoothstep(depth, 0.05, 1.4);
        color.setXYZ(i, 0.14 + 1.65 * lit, 0.09 + 1.91 * lit, 0.06 + 1.9 * lit);
      }
      part.geometry.setAttribute("color", color);
      part.material.vertexColors = true;
      return;
    }
    const start = robot.userData.contactOffsets[part.name];
    if (start === undefined) return;
    if (processed.has(part.geometry)) part.geometry = part.geometry.clone();
    processed.add(part.geometry);
    const colors = part.geometry.attributes.normal.clone();
    for (let i = 0; i < count; i++) {
      const open = visibility[start + i] / 255;
      const level = 0.27 + 0.73 * Math.pow(open, 1.65);
      colors.setXYZ(i, level, level + (1 - level) * 0.025, level + (1 - level) * 0.07);
    }
    part.geometry.setAttribute("color", colors);
    part.material.vertexColors = true;
  }

  robot.traverse((part) => {
    const joint = part.userData.pose_joint;
    if (pose.joints[joint]) {
      part.quaternion.multiply(offset(...pose.joints[joint]));
      joints.set(joint, { part, rest: part.quaternion.clone() });
    }
    if (part.isMesh) {
      const eye = /^Eye_([LR])_.*(?:pupil|catchlight)$/.exec(part.name);
      if (eye) {
        const turn = gaze[eye[1]];
        part.position.sub(eyePivot).applyQuaternion(turn).add(eyePivot);
        part.quaternion.premultiply(turn);
      }
      // Seat the display against the inner rim. A small gap here leaks light during motion.
      if (part.name.endsWith("internal_display")) part.position.z -= 0.004;
      part.material = finish(part);
      shade(part);
      part.castShadow = !/^(Eye|Visor|Badge)_/.test(part.name) && !part.material.transparent;
      part.receiveShadow = true;
    }
  });
  return joints;
}

// Combine rigid parts in the nearest animated joint's coordinates.
// The head and chest keep their own local coordinates for the surface shaders.
function combineParts(THREE, robot) {
  const moving = new Set([
    "neck", "antenna", "wave_shoulder", "wave_elbow", "wave_wrist", "wave_thumb_base",
    "fist_shoulder", "left_knee", "right_knee", "left_hip", "right_hip",
  ]);
  robot.updateMatrixWorld(true);
  const groups = new Map();
  robot.traverse((part) => {
    if (!part.isMesh || part.children.length || !part.geometry.hasAttribute("color")) return;
    let joint = part.parent;
    while (joint !== robot && !moving.has(joint.userData.pose_joint)) joint = joint.parent;
    const key = joint.id + ":" + part.material.id;
    if (!groups.has(key)) groups.set(key, { joint, parts: [] });
    groups.get(key).parts.push(part);
  });
  for (const { joint, parts } of groups.values()) {
    if (parts.length < 2) continue;
    const merged = new THREE.Mesh(undefined, parts[0].material);
    const geometry = merged.geometry;
    const count = parts.reduce((n, part) => n + part.geometry.attributes.position.count, 0);
    const attributes = ["position", "normal", "color"];
    for (const name of attributes) {
      const Attribute = parts[0].geometry.attributes[name].constructor;
      geometry.setAttribute(name, new Attribute(new Float32Array(count * 3), 3));
    }
    const indices = [];
    const inverse = joint.matrixWorld.clone().invert();
    let offset = 0;
    for (const part of parts) {
      const local = inverse.clone().multiply(part.matrixWorld);
      const source = part.geometry.clone().applyMatrix4(local);
      for (const name of attributes) {
        geometry.attributes[name].array.set(source.attributes[name].array, 3 * offset);
      }
      for (const index of source.index.array) indices.push(index + offset);
      offset += source.attributes.position.count;
      part.removeFromParent();
    }
    geometry.setIndex(indices);
    merged.castShadow = parts[0].castShadow;
    merged.receiveShadow = true;
    joint.add(merged);
  }
}

function lightScene(THREE, renderer, scene) {
  // Softbox reflections, a warm rim toward the sunrise and cold light beneath the boots.
  const studio = new THREE.Scene();
  studio.background = new THREE.Color(0x0e1b31);
  function panel(x, y, z, w, h, color, intensity) {
    const surface = new THREE.Mesh(
      new THREE.PlaneGeometry(w, h),
      new THREE.MeshBasicMaterial({ color: new THREE.Color(color).multiplyScalar(intensity), side: THREE.DoubleSide }),
    );
    surface.position.set(x, y, z);
    surface.lookAt(0, 0, 0);
    studio.add(surface);
  }
  panel(-5.5, 7.5, 6.2, 9.4, 6.1, 0xfff6ef, 4.75);
  panel(-7.8, 1, -2.8, 2.4, 8.8, 0xffcc9d, 6.8);
  panel(2.1, 7.6, -6.8, 9.4, 1.5, 0xd2efff, 3.1);
  panel(9, 2.3, -1.5, 1.7, 8, 0xb7dcff, 2.4);
  panel(4, -5, -5.5, 12.2, 2.2, 0x5bcddd, 2.5);
  panel(-2, -2, 8.8, 6.2, 5.2, 0xd5eaff, 0.99);
  const pmrem = new THREE.PMREMGenerator(renderer);
  scene.environment = pmrem.fromScene(studio, 0.035, 0.1, 40, { size: 128 }).texture;
  scene.environmentIntensity = 0.79;
  studio.children.forEach((p) => { p.geometry.dispose(); p.material.dispose(); });
  pmrem.dispose();

  function light(color, intensity, x, y, z) {
    const source = new THREE.DirectionalLight(color, intensity);
    source.position.set(x, y, z);
    scene.add(source);
    return source;
  }
  scene.add(new THREE.HemisphereLight(0xb9d7fe, 0x5a809d, 0.56));
  const key = light(0xfff7e8, 2.21, -5.8, 7.3, 4.1);
  key.castShadow = true;
  key.shadow.mapSize.set(1024, 1024);
  Object.assign(key.shadow.camera, { left: -4.5, right: 4.5, top: 4.5, bottom: -4.5, near: 0.5, far: 24 });
  key.shadow.normalBias = 0.018;
  key.shadow.bias = -0.00012;
  // Keep the sampled shadow tight to avoid grain on small joints.
  key.shadow.radius = 1.5;
  key.shadow.intensity = 0.62;
  light(0xffbf86, 4.6, -7.8, -2.6, -3.5);
  light(0xd2e8ff, 3.05, 3, 5.3, -8);
  light(0x62d7ff, 0.94, 2.8, -4.5, -6.5);
}

function animate(THREE, renderer, scene, camera, rig, joints, pose) {
  const canvas = renderer.domElement;
  const poster = mascot.querySelector(".space-robot");
  const ease = THREE.MathUtils.smootherstep;
  const home = camera.position.clone();
  const toView = camera.quaternion.clone().invert();
  const span = 2 * Math.tan(radians(camera.fov / 2));
  const across = new THREE.Vector3(1, 0, 0).applyQuaternion(camera.quaternion).multiplyScalar(span * pose.distance);
  const upward = new THREE.Vector3(0, 1, 0).applyQuaternion(camera.quaternion).multiplyScalar(span * pose.distance);
  const pivot = new THREE.Vector3(4.86626, 2.99142, -2.4602);
  const torso = rig.getObjectByName("Torso");
  const axle = new THREE.Vector3(1, 0, 0).applyQuaternion(torso.getWorldQuaternion(new THREE.Quaternion()));
  // A perpendicular axle puts the center of the orbit exactly at the world anchor.
  const axis = axle.projectOnPlane(pivot.clone().normalize()).normalize();
  const translation = new THREE.Vector3();
  const screen = new THREE.Vector3();
  const cropPoint = new THREE.Vector3();
  const silhouette = pose.silhouette.map((p) => new THREE.Vector3(...p));
  const offset = new THREE.Quaternion();
  const angles = new THREE.Euler();
  const flipTiming = new Animation(new KeyframeEffect(null, [], {
    duration: flipTime,
    easing: "cubic-bezier(0.42, 0, 0.18, 1)",
    fill: "both",
  }));
  let tileWidth = 0;
  let resized = true;
  let frame = 0;
  let last = 0;
  let idleTime = 0;
  let flipStart = null;
  let waveAt = nextWave();
  const waveDuration = 2.45;

  function nextWave() {
    return idleTime + 13 + Math.random() * 8;
  }

  function bend(name, x, y, z) {
    const { part, rest } = joints.get(name);
    offset.setFromEuler(angles.set(radians(x), radians(y), radians(z)));
    part.quaternion.copy(rest).multiply(offset);
  }

  function resize() {
    tileWidth = poster.getBoundingClientRect().width;
    const size = Math.min(1024, Math.ceil(tileWidth * 2));
    if (size && canvas.width !== size) renderer.setSize(size, size, false);
    resized = false;
  }

  function resetOrbit() {
    flipStart = null;
    camera.position.copy(home);
    camera.clearViewOffset();
    rig.quaternion.identity();
    canvas.style.transform = "";
  }

  function fly(angle) {
    rig.quaternion.setFromAxisAngle(axis, -angle);
    translation.copy(pivot).applyQuaternion(rig.quaternion).negate().add(pivot);
    // Moving the camera instead of the rig keeps the shadow map local.
    camera.position.copy(home).sub(translation);
    screen.copy(translation).applyQuaternion(toView);
    const depth = pose.distance - screen.z;
    const dx = screen.x / (span * depth);
    const dy = -screen.y / (span * depth);

    // The silhouette bounds the render target. CSS applies the same crop as the camera.
    let half = 0;
    for (const vertex of silhouette) {
      const p = cropPoint.copy(vertex).applyQuaternion(rig.quaternion).add(translation).applyQuaternion(toView);
      const k = 1 / (span * (pose.distance - p.z));
      half = Math.max(half, Math.abs(p.x * k - dx), Math.abs(-p.y * k - dy));
    }
    const pad = Math.max(1, 2 * half + 0.115);
    const left = dx + (1 - pad) / 2;
    const top = dy + (1 - pad) / 2;
    camera.setViewOffset(1, 1, left, top, pad, pad);
    canvas.style.transform = `translate3d(${tileWidth * left}px, ${tileWidth * top}px, 0) scale(${pad})`;
  }

  // The shoulder leads. The wrist follows the elbow through two soft, unequal sweeps.
  function liftArm(g) {
    return ease(g, 0, 0.24) * (1 - ease(g, 0.64, 0.93));
  }

  function waveHand(g) {
    const strength = ease(g, 0.12, 0.29) * (1 - ease(g, 0.58, 0.84));
    return strength * (1 - 0.35 * g) * Math.sin((g - 0.32) * Math.PI * 6.5);
  }

  function draw(now) {
    const flying = flipStart !== null;
    const fps = flying || idleTime >= waveAt ? 60 : 30;
    frame = requestAnimationFrame(draw);
    if (!resized && now - last < 1000 / fps - 1) return;
    if (resized) resize();
    if (last) idleTime += Math.min(now - last, 100) / 1000;
    last = now;

    const elapsed = flying ? now - flipStart : 0;
    const t = THREE.MathUtils.clamp(elapsed / flipTime, 0, 1);
    const landing = flying && elapsed >= flipWaveStart;
    if (landing) {
      // Start lifting the arm in flight and continue on the idle clock after touchdown.
      waveAt = idleTime - (elapsed - flipWaveStart) / 1000;
      if (t >= 1) resetOrbit();
    }
    let angle = 0;
    if (flipStart !== null) {
      flipTiming.currentTime = elapsed;
      angle = 2 * Math.PI * flipTiming.effect.getComputedTiming().progress;
      fly(angle);
    } else {
      rig.quaternion.identity();
    }
    const tuck = 0.5 - 0.5 * Math.cos(angle);
    if (idleTime >= waveAt + waveDuration) waveAt = nextWave();
    const g = Math.max(0, (idleTime - waveAt) / waveDuration);
    const launchFade = flipStart !== null ? 1 - ease(t, 0, 0.14) : 1;
    const greeting = landing ? 1 : launchFade;
    const shoulder = liftArm(g) * greeting;
    const elbow = liftArm(g - 0.035) * greeting;
    const wrist = liftArm(g - 0.07) * greeting;
    const wave = waveHand(g) * greeting;
    const hand = waveHand(g - 0.036) * greeting;

    // Drift in the camera plane. Ease back to the exact orbit for the flip.
    const idle = launchFade + (flipStart !== null ? ease(t, 0.86, 1) : 0);
    const phase = idleTime * 2 * Math.PI / 6.8;
    const bob = idle * Math.sin(phase);
    const sway = idle * Math.sin(phase * 0.63);
    const trailing = idle * Math.sin(phase - 0.65);
    rig.position.copy(across).multiplyScalar(0.005 * sway)
      .addScaledVector(upward, 0.012 * bob + 0.003 * shoulder);
    if (idle) {
      angles.set(radians(0.45 * trailing), radians(0.65 * sway), radians(0.85 * bob + 0.45 * shoulder));
      rig.quaternion.multiply(offset.setFromEuler(angles));
    }
    bend("neck", 1.2 * shoulder - 0.45 * trailing - 3 * tuck,
      0.7 * elbow, -1.35 * elbow - 0.4 * bob);
    bend("antenna", 0.7 * hand + 3.5 * Math.sin(angle), 0, trailing + 1.1 * hand - 2 * tuck);
    bend("wave_shoulder", 4 * shoulder, shoulder + 4 * tuck, -6.5 * shoulder + 0.6 * trailing + 5 * tuck);
    bend("wave_elbow", 4 * elbow, -6 * elbow + 3 * tuck, -10.5 * elbow + 4.25 * wave + 5 * tuck);
    bend("wave_wrist", 3 * hand, -3.5 * wrist, -4 * wrist + 14 * hand + 0.9 * trailing);
    bend("wave_thumb_base", 2 * wrist, 0, 6 * wrist);
    bend("fist_shoulder", 0, -2 * tuck, -3 * tuck - 0.7 * trailing);
    bend("left_knee", 7 * tuck + 1.5 * trailing, 0, 0);
    bend("right_knee", 10 * tuck - 1.1 * bob, 0, 0);
    bend("left_hip", -3 * tuck, 0, 0);
    bend("right_hip", -5 * tuck, 0, 0);
    renderer.render(scene, camera);
  }

  function update(active, still) {
    if (!active) {
      cancelAnimationFrame(frame);
      frame = last = 0;
      if (still) {
        resetOrbit();
        waveAt = nextWave();
        usePoster();
      }
      return;
    }
    if (frame || renderer.getContext().isContextLost()) return;
    if (mascot.disabled) {
      resize();
      renderer.render(scene, camera);
      mascot.classList.add("in-orbit");
      mascot.disabled = false;
    }
    frame = requestAnimationFrame(draw);
  }

  new ResizeObserver(() => { resized = true; }).observe(mascot);
  mascot.addEventListener("click", () => {
    if (flipStart === null) flipStart = performance.now();
  });
  canvas.addEventListener("webglcontextlost", () => update(false, true));
  mascot.append(canvas);
  return { update };
}
