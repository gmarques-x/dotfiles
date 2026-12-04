import {
  ADRS,
  COMMANDS,
  CONDUITS,
  CONDUIT_KINDS,
  FLOWS,
  HOME_TREE,
  LAYERS,
  NODES,
  THEMES,
  VAULT_TREE,
} from './data.js';
import { ArchitectureScene } from './scene.js';

const state = {
  themeId: 'atlas',
  flowId: 'overview',
  stepIndex: 0,
  selectedNodeId: 'vault',
  exploded: false,
  paused: false,
  inspectorOpen: true,
};

const els = {
  header: document.getElementById('site-header'),
  announcer: document.getElementById('live-announcer'),
  canvas: document.getElementById('arch-canvas'),
  labels: document.getElementById('scene-labels'),
  fallback: document.getElementById('webgl-fallback'),
  startTourBtn: document.getElementById('start-tour-btn'),
  nodeSelect: document.getElementById('node-select'),
  toggleInspectorBtn: document.getElementById('toggle-inspector-btn'),
  inspectorDrawer: document.getElementById('inspector-drawer'),
  inspectorBody: document.getElementById('inspector-body'),
  flowTitle: document.getElementById('flow-title'),
  flowDesc: document.getElementById('flow-desc'),
  stepControls: document.getElementById('step-controls'),
  stepCounter: document.getElementById('step-counter'),
  prevStepBtn: document.getElementById('prev-step-btn'),
  nextStepBtn: document.getElementById('next-step-btn'),
  nodeLayerLabel: document.getElementById('node-layer-label'),
  nodeTitle: document.getElementById('node-title'),
  nodeSummary: document.getElementById('node-summary'),
  nodeExtra: document.getElementById('node-extra'),
  nodeWhy: document.getElementById('node-why'),
  nodePaths: document.getElementById('node-paths'),
  nodeCommands: document.getElementById('node-commands'),
  nodeLinks: document.getElementById('node-links'),
  flowTablist: document.getElementById('flow-tablist'),
  explodeToggle: document.getElementById('explode-toggle'),
  pauseToggle: document.getElementById('pause-toggle'),
  resetViewBtn: document.getElementById('reset-view-btn'),
  conduitLegend: document.getElementById('conduit-legend'),
  workflowList: document.getElementById('workflow-list'),
  homeTreeList: document.getElementById('home-tree-list'),
  homeTreeDetail: document.getElementById('home-tree-detail'),
  vaultTreeList: document.getElementById('vault-tree-list'),
  vaultTreeDetail: document.getElementById('vault-tree-detail'),
  adrGrid: document.getElementById('adr-grid'),
  commandsTbody: document.getElementById('commands-tbody'),
};

function announce(message) {
  if (!els.announcer) return;
  els.announcer.textContent = '';
  requestAnimationFrame(() => {
    els.announcer.textContent = message;
  });
}

function getLayerLabel(layerId) {
  return LAYERS.find((l) => l.id === layerId)?.label || layerId;
}

function getNodeById(nodeId) {
  return NODES.find((n) => n.id === nodeId) || null;
}

let scene = null;

function renderNodeSelect() {
  const frag = document.createDocumentFragment();
  LAYERS.forEach((layer) => {
    const group = document.createElement('optgroup');
    group.label = layer.label;
    NODES.filter((n) => n.layer === layer.id).forEach((node) => {
      const option = document.createElement('option');
      option.value = node.id;
      option.textContent = node.shortLabel;
      group.appendChild(option);
    });
    frag.appendChild(group);
  });
  els.nodeSelect.appendChild(frag);
  els.nodeSelect.value = state.selectedNodeId;
}

function renderFlowTabs() {
  const frag = document.createDocumentFragment();
  FLOWS.forEach((flow) => {
    const tab = document.createElement('button');
    tab.type = 'button';
    tab.role = 'tab';
    tab.className = 'flow-tab';
    tab.id = `tab-${flow.id}`;
    tab.dataset.flowId = flow.id;
    const isSelected = flow.id === state.flowId;
    tab.setAttribute('aria-selected', String(isSelected));
    tab.tabIndex = isSelected ? 0 : -1;
    tab.textContent = flow.label;
    tab.addEventListener('click', () => setFlow(flow.id, { focusTab: false }));
    frag.appendChild(tab);
  });
  els.flowTablist.appendChild(frag);

  els.flowTablist.addEventListener('keydown', (event) => {
    const tabs = Array.from(els.flowTablist.querySelectorAll('[role="tab"]'));
    const currentIdx = tabs.indexOf(document.activeElement);
    if (currentIdx === -1) return;

    let nextIdx = currentIdx;
    if (event.key === 'ArrowRight') nextIdx = (currentIdx + 1) % tabs.length;
    else if (event.key === 'ArrowLeft') nextIdx = (currentIdx - 1 + tabs.length) % tabs.length;
    else if (event.key === 'Home') nextIdx = 0;
    else if (event.key === 'End') nextIdx = tabs.length - 1;
    else return;

    event.preventDefault();
    const targetTab = tabs[nextIdx];
    setFlow(targetTab.dataset.flowId, { focusTab: true });
  });
}

function renderConduitLegend() {
  const theme = THEMES[state.themeId];
  els.conduitLegend.innerHTML = '';
  Object.entries(CONDUIT_KINDS).forEach(([, meta]) => {
    const item = document.createElement('span');
    item.className = 'legend-item';
    const swatch = document.createElement('span');
    swatch.className = meta.dash ? 'legend-swatch is-dashed' : 'legend-swatch';
    swatch.style.setProperty('--swatch-color', theme[meta.colorKey] || theme.accent);
    const label = document.createElement('span');
    label.textContent = meta.label;
    item.append(swatch, label);
    els.conduitLegend.appendChild(item);
  });
}

function renderInspector() {
  const flow = FLOWS.find((f) => f.id === state.flowId) || FLOWS[0];
  const hasSteps = flow.steps && flow.steps.length > 0;

  if (hasSteps) {
    const step = flow.steps[state.stepIndex] || flow.steps[0];
    els.flowTitle.textContent = `${flow.headline}: ${step.title}`;
    els.flowDesc.textContent = step.detail;
    els.stepControls.hidden = false;
    els.stepCounter.textContent = `Step ${state.stepIndex + 1} of ${flow.steps.length}`;
  } else {
    els.flowTitle.textContent = flow.headline;
    els.flowDesc.textContent = flow.description;
    els.stepControls.hidden = true;
  }

  const node = getNodeById(state.selectedNodeId);
  if (!node) {
    els.nodeLayerLabel.textContent = '';
    els.nodeTitle.textContent = 'Select any 3D module';
    els.nodeSummary.textContent =
      'Click a 3D structure or choose a module above to inspect what it owns, why it lives there, and how data flows through it.';
    els.nodeExtra.hidden = true;
    return;
  }

  els.nodeSelect.value = node.id;
  els.nodeLayerLabel.textContent = getLayerLabel(node.layer);
  els.nodeTitle.textContent = node.title;
  els.nodeSummary.textContent = node.summary;
  els.nodeWhy.textContent = node.why;
  els.nodeExtra.hidden = false;

  els.nodePaths.innerHTML = '';
  node.paths.forEach((p) => {
    const li = document.createElement('li');
    li.textContent = p;
    els.nodePaths.appendChild(li);
  });

  els.nodeCommands.innerHTML = '';
  node.commands.forEach((cmd) => {
    const li = document.createElement('li');
    li.textContent = cmd;
    els.nodeCommands.appendChild(li);
  });

  els.nodeLinks.innerHTML = '';
  const related = CONDUITS.filter((c) => c.from === node.id || c.to === node.id);
  related.forEach((conduit) => {
    const isOutgoing = conduit.from === node.id;
    const other = getNodeById(isOutgoing ? conduit.to : conduit.from);
    if (!other) return;
    const li = document.createElement('li');
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = 'node-jump-link';
    btn.textContent = `${isOutgoing ? 'To' : 'From'} ${other.shortLabel}: ${conduit.label}`;
    btn.addEventListener('click', () => {
      selectNode(other.id, { flyCamera: true });
    });
    li.appendChild(btn);
    els.nodeLinks.appendChild(li);
  });
}

function setFlow(flowId, { focusTab = false, flyToFirstStep = true } = {}) {
  state.flowId = flowId;
  state.stepIndex = 0;

  const tabs = Array.from(els.flowTablist.querySelectorAll('[role="tab"]'));
  tabs.forEach((tab) => {
    const selected = tab.dataset.flowId === flowId;
    tab.setAttribute('aria-selected', String(selected));
    tab.tabIndex = selected ? 0 : -1;
    if (selected) {
      tab.scrollIntoView({ block: 'nearest', inline: 'nearest' });
      if (focusTab) tab.focus();
    }
  });

  scene?.setFlow(flowId);

  const flow = FLOWS.find((f) => f.id === flowId);
  if (flow?.steps?.length && flyToFirstStep) {
    const firstNodeId = flow.steps[0].nodeId;
    state.selectedNodeId = firstNodeId;
    scene?.selectNode(firstNodeId, { flyCamera: true });
  } else if (flowId === 'overview') {
    state.selectedNodeId = 'vault';
    scene?.resetCamera();
    scene?.selectNode('vault', { flyCamera: false });
  }

  renderInspector();
  if (flow) announce(`Switched workflow view to ${flow.label}`);
}

function selectNode(nodeId, { flyCamera = true } = {}) {
  state.selectedNodeId = nodeId;
  scene?.selectNode(nodeId, { flyCamera });
  renderInspector();
  const node = getNodeById(nodeId);
  if (node) announce(`Inspecting ${node.title}`);
}

function stepFlow(delta) {
  const flow = FLOWS.find((f) => f.id === state.flowId);
  if (!flow?.steps?.length) return;
  const count = flow.steps.length;
  state.stepIndex = (state.stepIndex + delta + count) % count;
  const step = flow.steps[state.stepIndex];
  selectNode(step.nodeId, { flyCamera: true });
}

function setTheme(themeId) {
  if (!THEMES[themeId]) return;
  state.themeId = themeId;
  document.documentElement.dataset.theme = themeId;
  scene?.applyTheme(THEMES[themeId]);
  renderConduitLegend();
  announce(`Switched palette to ${THEMES[themeId].label}`);
}

function renderBelowFold() {
  // Workflows list
  const wfFrag = document.createDocumentFragment();
  FLOWS.filter((f) => f.id !== 'overview').forEach((flow) => {
    const row = document.createElement('article');
    row.className = 'workflow-row';

    const title = document.createElement('h3');
    title.textContent = flow.headline;

    const mid = document.createElement('div');
    const summary = document.createElement('p');
    summary.className = 'workflow-summary';
    summary.textContent = flow.description;

    const chain = document.createElement('p');
    chain.className = 'workflow-steps-line';
    chain.textContent = flow.steps.map((s) => getNodeById(s.nodeId)?.shortLabel || s.nodeId).join(' -> ');

    mid.append(summary, chain);

    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = 'ghost-control';
    btn.textContent = 'Inspect in 3D';
    btn.addEventListener('click', () => {
      setFlow(flow.id, { flyToFirstStep: true });
      document.getElementById('stage-section').scrollIntoView({ behavior: 'smooth' });
    });

    row.append(title, mid, btn);
    wfFrag.appendChild(row);
  });
  els.workflowList.appendChild(wfFrag);

  // Directory explorers
  setupTreeExplorer(HOME_TREE, els.homeTreeList, els.homeTreeDetail);
  setupTreeExplorer(VAULT_TREE, els.vaultTreeList, els.vaultTreeDetail);

  // ADRs
  const adrFrag = document.createDocumentFragment();
  ADRS.forEach((adr) => {
    const card = document.createElement('article');
    card.className = 'adr-block';
    const meta = document.createElement('p');
    meta.className = 'adr-meta';
    meta.textContent = `${adr.id} · ${adr.date}`;
    const heading = document.createElement('h3');
    heading.textContent = adr.title;
    const body = document.createElement('p');
    body.textContent = adr.summary;
    card.append(meta, heading, body);
    adrFrag.appendChild(card);
  });
  els.adrGrid.appendChild(adrFrag);

  // Commands table
  const cmdFrag = document.createDocumentFragment();
  COMMANDS.forEach((item) => {
    const tr = document.createElement('tr');
    const tdCmd = document.createElement('td');
    const code = document.createElement('code');
    code.textContent = item.command;
    tdCmd.appendChild(code);

    const tdLayer = document.createElement('td');
    tdLayer.textContent = item.layer;

    const tdPurpose = document.createElement('td');
    tdPurpose.textContent = item.purpose;

    const tdCopy = document.createElement('td');
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.className = 'ghost-control';
    btn.textContent = 'Copy';
    btn.setAttribute('aria-label', `Copy command ${item.command}`);
    btn.addEventListener('click', async () => {
      try {
        await navigator.clipboard.writeText(item.command);
        btn.textContent = 'Copied';
        announce(`Copied ${item.command} to clipboard`);
        setTimeout(() => {
          btn.textContent = 'Copy';
        }, 1600);
      } catch {
        announce(`Command is ${item.command}`);
      }
    });
    tdCopy.appendChild(btn);

    tr.append(tdCmd, tdLayer, tdPurpose, tdCopy);
    cmdFrag.appendChild(tr);
  });
  els.commandsTbody.appendChild(cmdFrag);
}

function setupTreeExplorer(entries, listEl, detailEl) {
  let activeIndex = 0;

  const renderDetail = () => {
    const entry = entries[activeIndex];
    const buttons = listEl.querySelectorAll('[role="option"]');
    buttons.forEach((btn, idx) => {
      btn.setAttribute('aria-selected', String(idx === activeIndex));
    });

    detailEl.innerHTML = '';
    const title = document.createElement('strong');
    title.textContent = entry.path;
    const text = document.createElement('p');
    text.textContent = entry.detail;
    const jump = document.createElement('button');
    jump.type = 'button';
    jump.className = 'ghost-control';
    const target = getNodeById(entry.targetNode);
    jump.textContent = `Show ${target?.shortLabel || entry.targetNode} in 3D`;
    jump.addEventListener('click', () => {
      setFlow('overview', { flyToFirstStep: false });
      selectNode(entry.targetNode, { flyCamera: true });
      document.getElementById('stage-section').scrollIntoView({ behavior: 'smooth' });
    });

    detailEl.append(title, text, jump);
  };

  entries.forEach((entry, idx) => {
    const btn = document.createElement('button');
    btn.type = 'button';
    btn.role = 'option';
    btn.className = 'tree-item';
    btn.setAttribute('aria-selected', String(idx === 0));

    const pathSpan = document.createElement('span');
    pathSpan.className = 'tree-path';
    pathSpan.textContent = entry.path;

    const statusSpan = document.createElement('span');
    statusSpan.className = 'tree-status';
    statusSpan.textContent = entry.status;

    btn.append(pathSpan, statusSpan);
    btn.addEventListener('click', () => {
      activeIndex = idx;
      renderDetail();
    });
    listEl.appendChild(btn);
  });

  renderDetail();
}

function bindGlobalEvents() {
  document.querySelectorAll('input[name="site-theme"]').forEach((radio) => {
    radio.addEventListener('change', (event) => {
      if (event.target.checked) setTheme(event.target.value);
    });
  });

  els.startTourBtn.addEventListener('click', () => {
    setFlow('bootstrap', { focusTab: false, flyToFirstStep: true });
  });

  els.nodeSelect.addEventListener('change', (event) => {
    selectNode(event.target.value, { flyCamera: true });
  });

  els.toggleInspectorBtn.addEventListener('click', () => {
    state.inspectorOpen = !state.inspectorOpen;
    els.inspectorBody.hidden = !state.inspectorOpen;
    els.inspectorDrawer.classList.toggle('is-collapsed', !state.inspectorOpen);
    els.toggleInspectorBtn.setAttribute('aria-expanded', String(state.inspectorOpen));
    els.toggleInspectorBtn.textContent = state.inspectorOpen ? 'Hide panel' : 'Show panel';
  });

  els.prevStepBtn.addEventListener('click', () => stepFlow(-1));
  els.nextStepBtn.addEventListener('click', () => stepFlow(1));

  els.explodeToggle.addEventListener('change', (event) => {
    state.exploded = event.target.checked;
    scene?.setExploded(state.exploded);
    announce(state.exploded ? 'Expanded architecture layers vertically' : 'Collapsed architecture layers');
  });

  els.pauseToggle.addEventListener('change', (event) => {
    state.paused = event.target.checked;
    scene?.setPaused(state.paused);
    announce(state.paused ? 'Paused 3D conduit motion' : 'Resumed 3D conduit motion');
  });

  els.resetViewBtn.addEventListener('click', () => {
    setFlow('overview', { flyToFirstStep: false });
    scene?.resetCamera();
    announce('Reset 3D camera view');
  });

  window.addEventListener(
    'scroll',
    () => {
      els.header.classList.toggle('is-scrolled', window.scrollY > 24);
    },
    { passive: true }
  );

  window.addEventListener('keydown', (event) => {
    if (event.target.matches('input, select, textarea')) return;
    if (event.key >= '1' && event.key <= '5') {
      const idx = Number(event.key) - 1;
      if (FLOWS[idx]) setFlow(FLOWS[idx].id, { focusTab: false });
    } else if (event.key === 'Escape') {
      setFlow('overview', { flyToFirstStep: false });
      scene?.resetCamera();
    }
  });
}

function init() {
  renderNodeSelect();
  renderFlowTabs();
  renderConduitLegend();
  renderBelowFold();
  bindGlobalEvents();

  scene = new ArchitectureScene({
    canvas: els.canvas,
    labelsContainer: els.labels,
    theme: THEMES[state.themeId],
    onSelectNode: (nodeId) => {
      state.selectedNodeId = nodeId;
      renderInspector();
      const node = getNodeById(nodeId);
      if (node) announce(`Selected ${node.title}`);
    },
    onWebGLError: () => {
      els.fallback.hidden = false;
      els.labels.hidden = true;
    },
  });

  const reduced = window.matchMedia('(prefers-reduced-motion: reduce)').matches;
  if (reduced) {
    state.paused = true;
    els.pauseToggle.checked = true;
  }

  scene.selectNode(state.selectedNodeId, { flyCamera: false });
  renderInspector();
}

init();
