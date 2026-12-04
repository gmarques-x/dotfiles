import * as THREE from 'three';
import { OrbitControls } from './vendor/OrbitControls.js';
import { CONDUIT_KINDS, CONDUITS, FLOWS, LAYERS, NODES } from './data.js';

const DEFAULT_CAMERA_POS = new THREE.Vector3(12.2, 7.6, 16.2);
const DEFAULT_CAMERA_TARGET = new THREE.Vector3(-0.15, -0.15, 0.0);

function hexToColor(hex) {
  return new THREE.Color(hex);
}

function addWireOutline(mesh, color, opacity = 0.55) {
  const edges = new THREE.EdgesGeometry(mesh.geometry, 24);
  const line = new THREE.LineSegments(
    edges,
    new THREE.LineBasicMaterial({
      color,
      transparent: true,
      opacity,
    })
  );
  mesh.add(line);
  return line;
}

function buildNodeSculpture(shape, primaryColor, accentColor) {
  const group = new THREE.Group();
  const baseMat = new THREE.MeshStandardMaterial({
    color: primaryColor,
    roughness: 0.34,
    metalness: 0.42,
    emissive: primaryColor,
    emissiveIntensity: 0.16,
  });
  const glassMat = new THREE.MeshStandardMaterial({
    color: accentColor,
    roughness: 0.2,
    metalness: 0.25,
    transparent: true,
    opacity: 0.82,
    emissive: accentColor,
    emissiveIntensity: 0.24,
  });
  const wireRefs = [];
  let spinner = null;

  const trackWire = (mesh, col = accentColor, op = 0.6) => {
    wireRefs.push(addWireOutline(mesh, col, op));
  };

  // Subtle base plinth shared across sculptures so every node anchors cleanly to its layer plate
  const plinth = new THREE.Mesh(new THREE.CylinderGeometry(0.62, 0.68, 0.08, 6), baseMat);
  plinth.position.y = 0.04;
  trackWire(plinth, accentColor, 0.35);
  group.add(plinth);

  switch (shape) {
    case 'dual-monolith': {
      const left = new THREE.Mesh(new THREE.BoxGeometry(0.36, 0.96, 0.36), baseMat);
      left.position.set(-0.24, 0.54, 0);
      trackWire(left);
      const right = new THREE.Mesh(new THREE.BoxGeometry(0.36, 0.72, 0.36), glassMat);
      right.position.set(0.24, 0.42, 0);
      trackWire(right, primaryColor, 0.7);
      const bridge = new THREE.Mesh(new THREE.BoxGeometry(0.62, 0.09, 0.18), glassMat);
      bridge.position.set(0, 0.68, 0);
      group.add(left, right, bridge);
      break;
    }
    case 'vault-stack': {
      for (let i = 0; i < 3; i += 1) {
        const tier = new THREE.Mesh(
          new THREE.BoxGeometry(0.86 - i * 0.12, 0.14, 0.68 - i * 0.08),
          i === 1 ? glassMat : baseMat
        );
        tier.position.y = 0.22 + i * 0.23;
        trackWire(tier);
        group.add(tier);
      }
      const core = new THREE.Mesh(new THREE.CylinderGeometry(0.14, 0.14, 0.78, 12), glassMat);
      core.position.y = 0.46;
      group.add(core);
      break;
    }
    case 'hex-relay': {
      const tower = new THREE.Mesh(new THREE.CylinderGeometry(0.26, 0.36, 0.72, 6), baseMat);
      tower.position.y = 0.44;
      trackWire(tower);
      const ring = new THREE.Mesh(new THREE.TorusGeometry(0.42, 0.045, 8, 24), glassMat);
      ring.rotation.x = Math.PI * 0.38;
      ring.position.y = 0.56;
      spinner = ring;
      const tip = new THREE.Mesh(new THREE.ConeGeometry(0.16, 0.34, 6), glassMat);
      tip.position.y = 0.96;
      group.add(tower, ring, tip);
      break;
    }
    case 'para-core': {
      const core = new THREE.Mesh(new THREE.OctahedronGeometry(0.46, 0), glassMat);
      core.position.y = 0.72;
      trackWire(core, primaryColor, 0.85);
      const ringA = new THREE.Mesh(new THREE.TorusGeometry(0.66, 0.04, 10, 32), baseMat);
      ringA.rotation.x = Math.PI * 0.5;
      ringA.position.y = 0.36;
      const ringB = new THREE.Mesh(new THREE.TorusGeometry(0.56, 0.035, 10, 32), glassMat);
      ringB.rotation.x = Math.PI * 0.32;
      ringB.rotation.y = Math.PI * 0.22;
      ringB.position.y = 0.72;
      spinner = new THREE.Group();
      spinner.position.y = 0.72;
      ringB.position.y = 0;
      spinner.add(ringB);
      group.add(core, ringA, spinner);
      break;
    }
    case 'neural-octa': {
      const ico = new THREE.Mesh(new THREE.IcosahedronGeometry(0.38, 0), glassMat);
      ico.position.y = 0.6;
      trackWire(ico, primaryColor, 0.8);
      const frame = new THREE.Mesh(new THREE.BoxGeometry(0.76, 0.76, 0.76), baseMat);
      frame.position.y = 0.6;
      frame.visible = false;
      const bracket = new THREE.LineSegments(
        new THREE.EdgesGeometry(new THREE.OctahedronGeometry(0.56, 0)),
        new THREE.LineBasicMaterial({ color: accentColor, transparent: true, opacity: 0.75 })
      );
      bracket.position.y = 0.6;
      wireRefs.push(bracket);
      spinner = bracket;
      group.add(ico, bracket);
      break;
    }
    case 'crystal-facet': {
      const spire = new THREE.Mesh(new THREE.ConeGeometry(0.38, 1.08, 5), glassMat);
      spire.position.y = 0.62;
      trackWire(spire, primaryColor, 0.85);
      const side = new THREE.Mesh(new THREE.ConeGeometry(0.2, 0.58, 5), baseMat);
      side.position.set(0.32, 0.36, 0.16);
      side.rotation.z = -0.28;
      trackWire(side);
      group.add(spire, side);
      break;
    }
    case 'orbital-ring': {
      const sphere = new THREE.Mesh(new THREE.SphereGeometry(0.24, 18, 14), glassMat);
      sphere.position.y = 0.58;
      const orbitGroup = new THREE.Group();
      orbitGroup.position.y = 0.58;
      const r1 = new THREE.Mesh(new THREE.TorusGeometry(0.46, 0.04, 8, 28), baseMat);
      const r2 = new THREE.Mesh(new THREE.TorusGeometry(0.46, 0.04, 8, 28), glassMat);
      r2.rotation.y = Math.PI * 0.5;
      r1.rotation.x = Math.PI * 0.25;
      orbitGroup.add(r1, r2);
      spinner = orbitGroup;
      group.add(sphere, orbitGroup);
      break;
    }
    case 'command-tower': {
      const heights = [0.24, 0.48, 0.84];
      heights.forEach((h, idx) => {
        const block = new THREE.Mesh(
          new THREE.BoxGeometry(0.26, h, 0.56 - idx * 0.08),
          idx === 2 ? glassMat : baseMat
        );
        block.position.set(-0.28 + idx * 0.28, h * 0.5 + 0.08, 0);
        trackWire(block);
        group.add(block);
      });
      break;
    }
    case 'routing-hub': {
      const hub = new THREE.Mesh(new THREE.CylinderGeometry(0.36, 0.42, 0.44, 8), baseMat);
      hub.position.y = 0.3;
      trackWire(hub);
      for (let i = 0; i < 4; i += 1) {
        const arm = new THREE.Mesh(new THREE.BoxGeometry(0.14, 0.14, 0.44), glassMat);
        const angle = (Math.PI * 0.5) * i + Math.PI * 0.25;
        arm.position.set(Math.cos(angle) * 0.44, 0.32, Math.sin(angle) * 0.44);
        arm.rotation.y = -angle;
        group.add(arm);
      }
      const cap = new THREE.Mesh(new THREE.CylinderGeometry(0.18, 0.22, 0.26, 8), glassMat);
      cap.position.y = 0.62;
      group.add(hub, cap);
      break;
    }
    case 'prism-engine': {
      const prism = new THREE.Mesh(new THREE.CylinderGeometry(0.38, 0.38, 0.72, 3), glassMat);
      prism.position.y = 0.52;
      trackWire(prism, primaryColor, 0.85);
      spinner = prism;
      for (let i = 0; i < 3; i += 1) {
        const tile = new THREE.Mesh(new THREE.BoxGeometry(0.24, 0.24, 0.08), baseMat);
        const angle = (Math.PI * 2 * i) / 3;
        tile.position.set(Math.cos(angle) * 0.48, 0.42, Math.sin(angle) * 0.48);
        tile.lookAt(0, 0.42, 0);
        group.add(tile);
      }
      group.add(prism);
      break;
    }
    case 'bridge-arch': {
      const p1 = new THREE.Mesh(new THREE.BoxGeometry(0.26, 0.72, 0.34), baseMat);
      p1.position.set(-0.32, 0.44, 0);
      trackWire(p1);
      const p2 = new THREE.Mesh(new THREE.BoxGeometry(0.26, 0.72, 0.34), baseMat);
      p2.position.set(0.32, 0.44, 0);
      trackWire(p2);
      const span = new THREE.Mesh(new THREE.BoxGeometry(0.96, 0.18, 0.3), glassMat);
      span.position.set(0, 0.78, 0);
      trackWire(span);
      group.add(p1, p2, span);
      break;
    }
    case 'terminal-slab': {
      const slab = new THREE.Mesh(new THREE.BoxGeometry(0.96, 0.52, 0.56), baseMat);
      slab.position.y = 0.34;
      trackWire(slab);
      const bar1 = new THREE.Mesh(new THREE.BoxGeometry(0.54, 0.07, 0.08), glassMat);
      bar1.position.set(-0.1, 0.44, 0.28);
      const bar2 = new THREE.Mesh(new THREE.BoxGeometry(0.36, 0.07, 0.08), glassMat);
      bar2.position.set(-0.18, 0.3, 0.28);
      group.add(slab, bar1, bar2);
      break;
    }
    case 'system-plinth': {
      const left = new THREE.Mesh(new THREE.BoxGeometry(0.42, 0.62, 0.54), baseMat);
      left.position.set(-0.24, 0.39, 0);
      trackWire(left);
      const topRight = new THREE.Mesh(new THREE.BoxGeometry(0.4, 0.28, 0.54), glassMat);
      topRight.position.set(0.24, 0.56, 0);
      trackWire(topRight);
      const botRight = new THREE.Mesh(new THREE.BoxGeometry(0.4, 0.26, 0.54), baseMat);
      botRight.position.set(0.24, 0.21, 0);
      trackWire(botRight);
      group.add(left, topRight, botRight);
      break;
    }
    case 'studio-blocks':
    default: {
      const b1 = new THREE.Mesh(new THREE.BoxGeometry(0.44, 0.64, 0.44), baseMat);
      b1.position.set(-0.2, 0.4, -0.1);
      trackWire(b1);
      const b2 = new THREE.Mesh(new THREE.BoxGeometry(0.42, 0.44, 0.42), glassMat);
      b2.position.set(0.24, 0.3, 0.14);
      trackWire(b2);
      const beacon = new THREE.Mesh(new THREE.OctahedronGeometry(0.16, 0), glassMat);
      beacon.position.set(-0.2, 0.86, -0.1);
      spinner = beacon;
      group.add(b1, b2, beacon);
      break;
    }
  }

  return { group, baseMat, glassMat, wireRefs, spinner };
}

export class ArchitectureScene {
  constructor({ canvas, labelsContainer, theme, onSelectNode, onWebGLError }) {
    this.canvas = canvas;
    this.labelsContainer = labelsContainer;
    this.theme = theme;
    this.onSelectNode = onSelectNode;
    this.onWebGLError = onWebGLError;

    this.activeFlowId = 'overview';
    this.selectedNodeId = null;
    this.hoveredNodeId = null;
    this.exploded = false;
    this.paused = false;
    this.reducedMotion = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
    this.isInView = true;
    this.disposed = false;

    this.layerEntries = new Map();
    this.nodeEntries = new Map();
    this.conduitEntries = [];
    this.labelElements = new Map();
    this.pickableMeshes = [];

    this.pointerDownPos = { x: 0, y: 0 };
    this.pointerNDC = new THREE.Vector2(-99, -99);
    this.raycaster = new THREE.Raycaster();
    this.tmpVec = new THREE.Vector3();

    this.cameraAnim = null;
    this.lastTime = performance.now();
    this.rafId = 0;

    this._init();
  }

  _init() {
    try {
      this.renderer = new THREE.WebGLRenderer({
        canvas: this.canvas,
        antialias: true,
        alpha: true,
        powerPreference: 'high-performance',
      });
    } catch (err) {
      this.onWebGLError?.(err);
      return;
    }

    if (!this.renderer.getContext()) {
      this.onWebGLError?.(new Error('WebGL context unavailable'));
      return;
    }

    this.renderer.setPixelRatio(Math.min(window.devicePixelRatio || 1, 2));
    this.renderer.toneMapping = THREE.ACESFilmicToneMapping;
    this.renderer.toneMappingExposure = 1.08;

    this.scene = new THREE.Scene();

    this.camera = new THREE.PerspectiveCamera(42, 1, 0.1, 140);
    this.camera.position.copy(DEFAULT_CAMERA_POS);

    this.controls = new OrbitControls(this.camera, this.canvas);
    this.controls.target.copy(DEFAULT_CAMERA_TARGET);
    this.controls.enableDamping = true;
    this.controls.dampingFactor = 0.06;
    this.controls.enablePan = true;
    this.controls.minDistance = 7;
    this.controls.maxDistance = 36;
    this.controls.maxPolarAngle = Math.PI * 0.64;
    this.controls.minPolarAngle = Math.PI * 0.12;
    this.controls.addEventListener('start', () => {
      this.cameraAnim = null;
    });

    this._setupLighting();
    this._buildLayers();
    this._buildNodes();
    this._buildConduits();
    this._buildLabels();
    this._bindEvents();
    this._resize();
    this.applyTheme(this.theme);
    this._refreshVisibility();
    this._animate();
  }

  _setupLighting() {
    this.ambientLight = new THREE.AmbientLight(0xffffff, 0.85);
    this.hemiLight = new THREE.HemisphereLight(0xf6ede0, 0x1b1917, 0.75);
    this.keyLight = new THREE.DirectionalLight(0xfff1dc, 1.8);
    this.keyLight.position.set(11, 16, 12);
    this.rimLight = new THREE.DirectionalLight(0x88b4d8, 0.9);
    this.rimLight.position.set(-12, 8, -10);
    this.scene.add(this.ambientLight, this.hemiLight, this.keyLight, this.rimLight);
  }

  _buildLayers() {
    LAYERS.forEach((layer) => {
      const group = new THREE.Group();
      group.position.y = layer.y;

      const planeGeo = new THREE.BoxGeometry(layer.width, 0.06, layer.depth);
      const plateMat = new THREE.MeshStandardMaterial({
        color: hexToColor(this.theme.surface),
        roughness: 0.7,
        metalness: 0.15,
        transparent: true,
        opacity: 0.52,
      });
      const plate = new THREE.Mesh(planeGeo, plateMat);
      group.add(plate);

      const frameGeo = new THREE.EdgesGeometry(planeGeo);
      const frameMat = new THREE.LineBasicMaterial({
        color: hexToColor(this.theme[layer.colorKey] || this.theme.accent),
        transparent: true,
        opacity: 0.42,
      });
      const frame = new THREE.LineSegments(frameGeo, frameMat);
      group.add(frame);

      const grid = new THREE.GridHelper(layer.width - 0.6, 12, 0x444444, 0x333333);
      grid.scale.z = (layer.depth - 0.6) / (layer.width - 0.6);
      grid.position.y = 0.036;
      grid.material.transparent = true;
      grid.material.opacity = 0.24;
      group.add(grid);

      this.scene.add(group);
      this.layerEntries.set(layer.id, {
        def: layer,
        group,
        plateMat,
        frameMat,
        grid,
        currentY: layer.y,
        targetY: layer.y,
      });
    });
  }

  _buildNodes() {
    NODES.forEach((node) => {
      const layerEntry = this.layerEntries.get(node.layer);
      const primaryHex = this.theme.surfaceElevated;
      const accentHex = this.theme[node.colorKey] || this.theme.accent;
      const sculpture = buildNodeSculpture(node.shape, hexToColor(primaryHex), hexToColor(accentHex));

      sculpture.group.position.set(node.pos[0], layerEntry.currentY + 0.03, node.pos[1]);
      sculpture.group.userData.nodeId = node.id;

      // Invisible hit sphere so thin shapes are effortless to click and hover
      const hitMesh = new THREE.Mesh(
        new THREE.CylinderGeometry(0.75, 0.75, 1.25, 10),
        new THREE.MeshBasicMaterial({ visible: false })
      );
      hitMesh.position.y = 0.58;
      hitMesh.userData.nodeId = node.id;
      sculpture.group.add(hitMesh);
      this.pickableMeshes.push(hitMesh);

      this.scene.add(sculpture.group);
      this.nodeEntries.set(node.id, {
        def: node,
        ...sculpture,
        hitMesh,
        targetScale: 1,
        currentScale: 1,
      });
    });
  }

  _makeConduitCurve(fromNode, toNode, arcLift = 0.4) {
    const fromLayer = this.layerEntries.get(fromNode.layer);
    const toLayer = this.layerEntries.get(toNode.layer);
    const start = new THREE.Vector3(fromNode.pos[0], fromLayer.currentY + 0.42, fromNode.pos[1]);
    const end = new THREE.Vector3(toNode.pos[0], toLayer.currentY + 0.42, toNode.pos[1]);
    const mid = start.clone().lerp(end, 0.5);
    const dist = start.distanceTo(end);
    mid.y += arcLift + Math.min(0.9, dist * 0.06);
    if (fromNode.layer === toNode.layer) {
      mid.y += 0.45;
    }
    return new THREE.CatmullRomCurve3([start, mid, end]);
  }

  _buildConduits() {
    this.conduitGroup = new THREE.Group();
    this.scene.add(this.conduitGroup);

    CONDUITS.forEach((conduit, idx) => {
      const fromNode = this.nodeEntries.get(conduit.from)?.def;
      const toNode = this.nodeEntries.get(conduit.to)?.def;
      if (!fromNode || !toNode) return;

      const kindMeta = CONDUIT_KINDS[conduit.kind] || CONDUIT_KINDS.symlink;
      const color = hexToColor(this.theme[kindMeta.colorKey] || this.theme.accent);
      const curve = this._makeConduitCurve(fromNode, toNode, conduit.arcLift);
      const geo = new THREE.TubeGeometry(curve, 28, 0.028, 6, false);
      const mat = new THREE.MeshBasicMaterial({
        color,
        transparent: true,
        opacity: 0.45,
      });
      const mesh = new THREE.Mesh(geo, mat);
      this.conduitGroup.add(mesh);

      const pulses = [];
      for (let p = 0; p < 2; p += 1) {
        const pulseMat = new THREE.MeshBasicMaterial({
          color,
          transparent: true,
          opacity: 0.92,
        });
        const pulse = new THREE.Mesh(new THREE.SphereGeometry(0.065, 10, 10), pulseMat);
        this.conduitGroup.add(pulse);
        pulses.push({ mesh: pulse, mat: pulseMat, offset: (idx * 0.17 + p * 0.5) % 1 });
      }

      this.conduitEntries.push({
        def: conduit,
        kindMeta,
        fromNode,
        toNode,
        curve,
        mesh,
        mat,
        pulses,
      });
    });
  }

  _rebuildConduitGeometries() {
    this.conduitEntries.forEach((entry) => {
      entry.curve = this._makeConduitCurve(entry.fromNode, entry.toNode, entry.def.arcLift);
      entry.mesh.geometry.dispose();
      entry.mesh.geometry = new THREE.TubeGeometry(entry.curve, 28, 0.028, 6, false);
    });
  }

  _buildLabels() {
    if (!this.labelsContainer) return;
    this.labelsContainer.innerHTML = '';
    NODES.forEach((node) => {
      const btn = document.createElement('button');
      btn.type = 'button';
      btn.className = 'scene-label';
      btn.dataset.nodeId = node.id;
      btn.textContent = node.shortLabel;
      btn.setAttribute('aria-label', `Inspect ${node.title}`);
      btn.addEventListener('click', (event) => {
        event.stopPropagation();
        this.selectNode(node.id, { flyCamera: true });
        this.onSelectNode?.(node.id);
      });
      this.labelsContainer.appendChild(btn);
      this.labelElements.set(node.id, btn);
    });
  }

  _bindEvents() {
    this._onPointerMove = (event) => {
      const rect = this.canvas.getBoundingClientRect();
      this.pointerNDC.x = ((event.clientX - rect.left) / rect.width) * 2 - 1;
      this.pointerNDC.y = -((event.clientY - rect.top) / rect.height) * 2 + 1;
      this.raycaster.setFromCamera(this.pointerNDC, this.camera);
      const hits = this.raycaster.intersectObjects(this.pickableMeshes, false);
      const hitId = hits.length > 0 ? hits[0].object.userData.nodeId : null;
      if (hitId !== this.hoveredNodeId) {
        this.hoveredNodeId = hitId;
        this.canvas.style.cursor = hitId ? 'pointer' : 'grab';
        this._refreshVisibility();
      }
    };

    this._onPointerDown = (event) => {
      this.pointerDownPos = { x: event.clientX, y: event.clientY };
    };

    this._onPointerUp = (event) => {
      const dx = event.clientX - this.pointerDownPos.x;
      const dy = event.clientY - this.pointerDownPos.y;
      if (Math.hypot(dx, dy) > 6) return;

      const rect = this.canvas.getBoundingClientRect();
      this.pointerNDC.x = ((event.clientX - rect.left) / rect.width) * 2 - 1;
      this.pointerNDC.y = -((event.clientY - rect.top) / rect.height) * 2 + 1;
      this.raycaster.setFromCamera(this.pointerNDC, this.camera);
      const hits = this.raycaster.intersectObjects(this.pickableMeshes, false);
      if (hits.length > 0) {
        const nodeId = hits[0].object.userData.nodeId;
        this.selectNode(nodeId, { flyCamera: true });
        this.onSelectNode?.(nodeId);
      }
    };

    this.canvas.addEventListener('pointermove', this._onPointerMove);
    this.canvas.addEventListener('pointerdown', this._onPointerDown);
    this.canvas.addEventListener('pointerup', this._onPointerUp);

    this._resizeObserver = new ResizeObserver(() => this._resize());
    this._resizeObserver.observe(this.canvas.parentElement || this.canvas);

    this._intersectionObserver = new IntersectionObserver(
      (entries) => {
        this.isInView = entries[0]?.isIntersecting ?? true;
      },
      { threshold: 0.05 }
    );
    this._intersectionObserver.observe(this.canvas.parentElement || this.canvas);
  }

  _resize() {
    if (!this.renderer || !this.camera) return;
    const parent = this.canvas.parentElement || this.canvas;
    const width = Math.max(1, parent.clientWidth);
    const height = Math.max(1, parent.clientHeight);
    this.camera.aspect = width / height;
    this.camera.updateProjectionMatrix();
    this.renderer.setSize(width, height, false);
  }

  applyTheme(theme) {
    this.theme = theme;
    if (!this.scene) return;

    this.scene.fog = new THREE.FogExp2(hexToColor(theme.bg), 0.017);

    this.layerEntries.forEach((entry) => {
      entry.plateMat.color.copy(hexToColor(theme.surface));
      entry.frameMat.color.copy(hexToColor(theme[entry.def.colorKey] || theme.accent));
      const gridColors = hexToColor(theme.border);
      entry.grid.material.color.copy(gridColors);
    });

    this.nodeEntries.forEach((entry) => {
      const primary = hexToColor(theme.surfaceElevated);
      const accent = hexToColor(theme[entry.def.colorKey] || theme.accent);
      entry.baseMat.color.copy(primary);
      entry.baseMat.emissive.copy(primary);
      entry.glassMat.color.copy(accent);
      entry.glassMat.emissive.copy(accent);
      entry.wireRefs.forEach((line) => {
        line.material.color.copy(accent);
      });
    });

    this.conduitEntries.forEach((entry) => {
      const col = hexToColor(theme[entry.kindMeta.colorKey] || theme.accent);
      entry.mat.color.copy(col);
      entry.pulses.forEach((p) => p.mat.color.copy(col));
    });
  }

  setFlow(flowId) {
    this.activeFlowId = flowId || 'overview';
    this._refreshVisibility();
  }

  selectNode(nodeId, { flyCamera = false } = {}) {
    this.selectedNodeId = nodeId;
    this._refreshVisibility();
    if (flyCamera && nodeId) {
      const entry = this.nodeEntries.get(nodeId);
      if (entry) {
        const pos = entry.group.position;
        const offset = entry.def.cameraOffset || [4.4, 2.4, 5.0];
        this._flyTo(
          new THREE.Vector3(pos.x + offset[0], pos.y + offset[1], pos.z + offset[2]),
          new THREE.Vector3(pos.x, pos.y + 0.35, pos.z)
        );
      }
    }
  }

  setExploded(exploded) {
    this.exploded = Boolean(exploded);
    this.layerEntries.forEach((entry) => {
      entry.targetY = this.exploded ? entry.def.explodedY : entry.def.y;
    });
  }

  setPaused(paused) {
    this.paused = Boolean(paused);
  }

  resetCamera() {
    this.selectedNodeId = null;
    this._refreshVisibility();
    this._flyTo(DEFAULT_CAMERA_POS.clone(), DEFAULT_CAMERA_TARGET.clone());
  }

  _flyTo(toPos, toTarget) {
    if (this.reducedMotion) {
      this.camera.position.copy(toPos);
      this.controls.target.copy(toTarget);
      this.controls.update();
      return;
    }
    this.cameraAnim = {
      fromPos: this.camera.position.clone(),
      toPos,
      fromTarget: this.controls.target.clone(),
      toTarget,
      progress: 0,
      duration: 0.72,
    };
  }

  _getFlowActiveNodes() {
    if (this.activeFlowId === 'overview') return null;
    const flow = FLOWS.find((f) => f.id === this.activeFlowId);
    const set = new Set();
    if (flow?.steps?.length) {
      flow.steps.forEach((s) => set.add(s.nodeId));
    }
    CONDUITS.forEach((c) => {
      if (c.flows.includes(this.activeFlowId)) {
        set.add(c.from);
        set.add(c.to);
      }
    });
    return set;
  }

  _refreshVisibility() {
    const activeSet = this._getFlowActiveNodes();
    const hasSelection = Boolean(this.selectedNodeId);

    const connectedToSelected = new Set();
    if (hasSelection) {
      connectedToSelected.add(this.selectedNodeId);
      CONDUITS.forEach((c) => {
        if (c.from === this.selectedNodeId) connectedToSelected.add(c.to);
        if (c.to === this.selectedNodeId) connectedToSelected.add(c.from);
      });
    }

    this.nodeEntries.forEach((entry, id) => {
      const inFlow = !activeSet || activeSet.has(id);
      const inSelection = !hasSelection || connectedToSelected.has(id);
      const isSelected = id === this.selectedNodeId;
      const isHovered = id === this.hoveredNodeId;

      let activeWeight = 1;
      if (!inFlow) activeWeight = 0.22;
      else if (hasSelection && !inSelection) activeWeight = 0.35;

      entry.baseMat.emissiveIntensity = isSelected ? 0.55 : isHovered ? 0.35 : 0.14 * activeWeight;
      entry.glassMat.emissiveIntensity = isSelected ? 0.85 : isHovered ? 0.52 : 0.24 * activeWeight;
      entry.glassMat.opacity = activeWeight < 0.5 ? 0.32 : 0.88;
      entry.targetScale = isSelected ? 1.24 : isHovered ? 1.12 : activeWeight < 0.5 ? 0.9 : 1.0;

      const labelBtn = this.labelElements.get(id);
      if (labelBtn) {
        labelBtn.classList.toggle('is-selected', isSelected);
        labelBtn.classList.toggle('is-hovered', isHovered);
        labelBtn.classList.toggle('is-dimmed', activeWeight < 0.5);
      }
    });

    this.conduitEntries.forEach((entry) => {
      const inFlow = this.activeFlowId === 'overview' || entry.def.flows.includes(this.activeFlowId);
      const touchesSelected =
        !hasSelection || entry.def.from === this.selectedNodeId || entry.def.to === this.selectedNodeId;
      const active = inFlow && touchesSelected;

      entry.mat.opacity = active ? 0.78 : inFlow ? 0.22 : 0.08;
      entry.pulses.forEach((p) => {
        p.mesh.visible = active;
      });
    });
  }

  _updateProjectedLabels() {
    if (!this.labelsContainer || !this.camera) return;
    const width = this.canvas.clientWidth;
    const height = this.canvas.clientHeight;
    if (!width || !height) return;
    const compact = width < 720;

    this.nodeEntries.forEach((entry, id) => {
      const label = this.labelElements.get(id);
      if (!label) return;

      const worldPos = this.tmpVec.copy(entry.group.position);
      worldPos.y += 1.15;
      worldPos.project(this.camera);

      const behindCamera = worldPos.z > 1 || worldPos.z < -1;
      const hideOnMobile = compact && label.classList.contains('is-dimmed') && !label.classList.contains('is-selected');
      if (behindCamera || hideOnMobile) {
        label.style.opacity = '0';
        label.style.pointerEvents = 'none';
        return;
      }

      const x = (worldPos.x * 0.5 + 0.5) * width;
      const y = (-worldPos.y * 0.5 + 0.5) * height;
      const edgePadX = compact ? 74 : 56;
      const inHeroBox = !compact && x < 385 && y < 335;
      const inInspectorBox = !compact && x > width - 395 && y > 68 && y < height - 96;
      const inDockBox = !compact && y > height - 118;
      const outOfBounds =
        x < edgePadX ||
        x > width - edgePadX ||
        y < 76 ||
        y > height - 24 ||
        inHeroBox ||
        inInspectorBox ||
        inDockBox;

      if (outOfBounds) {
        label.style.opacity = '0';
        label.style.pointerEvents = 'none';
      } else {
        label.style.opacity = '';
        label.style.pointerEvents = '';
        label.style.transform = `translate3d(${x.toFixed(1)}px, ${y.toFixed(1)}px, 0) translate(-50%, -100%)`;
      }
    });
  }

  _animate = () => {
    if (this.disposed) return;
    this.rafId = requestAnimationFrame(this._animate);
    if (!this.isInView) return;

    const now = performance.now();
    const dt = Math.min(0.05, (now - this.lastTime) / 1000);
    this.lastTime = now;

    // Smooth camera transition
    if (this.cameraAnim) {
      this.cameraAnim.progress = Math.min(1, this.cameraAnim.progress + dt / this.cameraAnim.duration);
      const t = 1 - Math.pow(1 - this.cameraAnim.progress, 3);
      this.camera.position.lerpVectors(this.cameraAnim.fromPos, this.cameraAnim.toPos, t);
      this.controls.target.lerpVectors(this.cameraAnim.fromTarget, this.cameraAnim.toTarget, t);
      if (this.cameraAnim.progress >= 1) {
        this.cameraAnim = null;
      }
    }

    // Smooth layer explode transitions and re-anchor conduits when moving
    let layersMoving = false;
    this.layerEntries.forEach((entry) => {
      const diff = entry.targetY - entry.currentY;
      if (Math.abs(diff) > 0.002) {
        entry.currentY += diff * Math.min(1, dt * 8);
        entry.group.position.y = entry.currentY;
        layersMoving = true;
      } else if (entry.currentY !== entry.targetY) {
        entry.currentY = entry.targetY;
        entry.group.position.y = entry.currentY;
        layersMoving = true;
      }
    });

    this.nodeEntries.forEach((entry) => {
      const layer = this.layerEntries.get(entry.def.layer);
      entry.group.position.y = layer.currentY + 0.03;
      const scaleDiff = entry.targetScale - entry.currentScale;
      if (Math.abs(scaleDiff) > 0.002) {
        entry.currentScale += scaleDiff * Math.min(1, dt * 9);
        entry.group.scale.setScalar(entry.currentScale);
      }
      if (!this.paused && !this.reducedMotion && entry.spinner) {
        entry.spinner.rotation.y += dt * 0.55;
      }
    });

    if (layersMoving) {
      this._rebuildConduitGeometries();
    }

    if (!this.paused && !this.reducedMotion) {
      const timeSec = now * 0.00028;
      this.conduitEntries.forEach((entry) => {
        entry.pulses.forEach((p) => {
          if (!p.mesh.visible) return;
          const u = (timeSec + p.offset) % 1;
          entry.curve.getPointAt(u, p.mesh.position);
        });
      });
    }

    this.controls.update();
    this.renderer.render(this.scene, this.camera);
    this._updateProjectedLabels();
  };

  dispose() {
    this.disposed = true;
    cancelAnimationFrame(this.rafId);
    this._resizeObserver?.disconnect();
    this._intersectionObserver?.disconnect();
    this.canvas.removeEventListener('pointermove', this._onPointerMove);
    this.canvas.removeEventListener('pointerdown', this._onPointerDown);
    this.canvas.removeEventListener('pointerup', this._onPointerUp);
    this.controls?.dispose();
    this.renderer?.dispose();
  }
}
