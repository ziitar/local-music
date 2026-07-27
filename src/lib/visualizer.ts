const SPECTRUM_POINT_COUNT = 128;
const TWO_PI = Math.PI * 2;

type EnergyBand = 'bass' | 'mid' | 'treble';

interface RibbonConfig {
  color: readonly [number, number, number];
  center: number;
  spread: number;
  maxHeight: number;
  frequencyStart: number;
  frequencyEnd: number;
  energyBand: EnergyBand;
  phase: number;
  speed: number;
  detail: number;
  lowerScale: number;
  beatBoost: number;
  fillAlpha: number;
}

export interface VisualizerState {
  time: number;
  lastTimestamp: number;
  bass: number;
  mid: number;
  treble: number;
  averageBass: number;
  previousBass: number;
  beatPulse: number;
  spectrum: Float32Array;
}

const RIBBONS: readonly RibbonConfig[] = [
  {
    color: [30, 105, 255],
    center: 0.38,
    spread: 0.31,
    maxHeight: 0.32,
    frequencyStart: 0,
    frequencyEnd: 0.34,
    energyBand: 'bass',
    phase: 0.08,
    speed: 0.42,
    detail: 1.8,
    lowerScale: 0.48,
    beatBoost: 0.95,
    fillAlpha: 0.072,
  },
  {
    color: [0, 226, 255],
    center: 0.53,
    spread: 0.27,
    maxHeight: 0.27,
    frequencyStart: 0.08,
    frequencyEnd: 0.58,
    energyBand: 'mid',
    phase: 0.31,
    speed: -0.55,
    detail: 2.4,
    lowerScale: 0.7,
    beatBoost: 0.55,
    fillAlpha: 0.066,
  },
  {
    color: [35, 255, 218],
    center: 0.62,
    spread: 0.2,
    maxHeight: 0.25,
    frequencyStart: 0.2,
    frequencyEnd: 0.68,
    energyBand: 'mid',
    phase: 0.63,
    speed: 0.68,
    detail: 2.9,
    lowerScale: 0.82,
    beatBoost: 0.42,
    fillAlpha: 0.058,
  },
  {
    color: [126, 77, 255],
    center: 0.43,
    spread: 0.24,
    maxHeight: 0.22,
    frequencyStart: 0.16,
    frequencyEnd: 0.72,
    energyBand: 'mid',
    phase: 0.78,
    speed: -0.76,
    detail: 3.3,
    lowerScale: 0.92,
    beatBoost: 0.38,
    fillAlpha: 0.062,
  },
  {
    color: [242, 67, 210],
    center: 0.35,
    spread: 0.22,
    maxHeight: 0.18,
    frequencyStart: 0.42,
    frequencyEnd: 0.92,
    energyBand: 'treble',
    phase: 0.46,
    speed: 0.94,
    detail: 4.1,
    lowerScale: 1.08,
    beatBoost: 0.3,
    fillAlpha: 0.055,
  },
  {
    color: [255, 65, 105],
    center: 0.72,
    spread: 0.19,
    maxHeight: 0.17,
    frequencyStart: 0.5,
    frequencyEnd: 1,
    energyBand: 'treble',
    phase: 0.18,
    speed: -1.08,
    detail: 4.7,
    lowerScale: 0.6,
    beatBoost: 0.26,
    fillAlpha: 0.052,
  },
  {
    color: [255, 205, 58],
    center: 0.8,
    spread: 0.17,
    maxHeight: 0.1,
    frequencyStart: 0.62,
    frequencyEnd: 1,
    energyBand: 'treble',
    phase: 0.9,
    speed: 1.2,
    detail: 5.2,
    lowerScale: 0.42,
    beatBoost: 0.24,
    fillAlpha: 0.047,
  },
];

export function createVisualizerState(): VisualizerState {
  return {
    time: 0,
    lastTimestamp: 0,
    bass: 0,
    mid: 0,
    treble: 0,
    averageBass: 0,
    previousBass: 0,
    beatPulse: 0,
    spectrum: new Float32Array(SPECTRUM_POINT_COUNT),
  };
}

function clamp(value: number, min: number, max: number): number {
  return Math.min(max, Math.max(min, value));
}

function rgba(
  color: readonly [number, number, number],
  alpha: number,
): string {
  return `rgba(${color[0]},${color[1]},${color[2]},${alpha})`;
}

function easeToward(
  current: number,
  target: number,
  deltaSeconds: number,
  attack: number,
  release: number,
): number {
  const rate = target > current ? attack : release;
  return current + (target - current) * (1 - Math.exp(-rate * deltaSeconds));
}

function bandRms(
  frequencyData: Uint8Array,
  startBin: number,
  endBin: number,
): number {
  const start = clamp(Math.floor(startBin), 0, frequencyData.length);
  const end = clamp(Math.ceil(endBin), start, frequencyData.length);
  if (start === end) return 0;

  let squareSum = 0;
  for (let index = start; index < end; index += 1) {
    const value = frequencyData[index] / 255;
    squareSum += value * value;
  }

  return Math.sqrt(squareSum / (end - start));
}

function updateAnalysis(
  frequencyData: Uint8Array,
  state: VisualizerState,
  deltaSeconds: number,
): void {
  const highestUsefulBin = Math.max(
    1,
    Math.min(frequencyData.length - 1, 140),
  );
  const spectrumAttack = 1 - Math.exp(-22 * deltaSeconds);
  const spectrumRelease = 1 - Math.exp(-5.5 * deltaSeconds);

  for (let index = 0; index < state.spectrum.length; index += 1) {
    const position = index / (state.spectrum.length - 1);
    const logarithmicPosition = (Math.pow(18, position) - 1) / 17;
    const sourceBin = 1 + Math.round(
      logarithmicPosition * (highestUsefulBin - 1),
    );
    const rawValue = frequencyData[sourceBin] / 255;
    const noiseGatedValue = Math.pow(
      clamp((rawValue - 0.025) / 0.975, 0, 1),
      1.35,
    );
    const currentValue = state.spectrum[index];
    const smoothing = noiseGatedValue > currentValue
      ? spectrumAttack
      : spectrumRelease;

    state.spectrum[index] +=
      (noiseGatedValue - currentValue) * smoothing;
  }

  const bassTarget = bandRms(frequencyData, 1, 6);
  const midTarget = bandRms(frequencyData, 5, 36);
  const trebleTarget = bandRms(frequencyData, 30, 140);

  state.bass = easeToward(
    state.bass,
    bassTarget,
    deltaSeconds,
    24,
    7,
  );
  state.mid = easeToward(state.mid, midTarget, deltaSeconds, 18, 6);
  state.treble = easeToward(
    state.treble,
    trebleTarget,
    deltaSeconds,
    14,
    5,
  );

  state.averageBass = easeToward(
    state.averageBass,
    state.bass,
    deltaSeconds,
    1.4,
    1.4,
  );

  const bassTransient = Math.max(0, state.bass - state.previousBass);
  const beatThreshold = state.averageBass * 1.08 + 0.018;
  const beatCandidate = state.bass > 0.11
    ? clamp(
      (state.bass - beatThreshold) * 4.4 + bassTransient * 6.5,
      0,
      1,
    )
    : 0;

  state.beatPulse = Math.max(
    beatCandidate,
    state.beatPulse * Math.exp(-7.2 * deltaSeconds),
  );
  state.previousBass = state.bass;
}

function sampleSpectrum(state: VisualizerState, position: number): number {
  const scaledIndex = clamp(position, 0, 1) * (state.spectrum.length - 1);
  const lowerIndex = Math.floor(scaledIndex);
  const upperIndex = Math.min(lowerIndex + 1, state.spectrum.length - 1);
  const mix = scaledIndex - lowerIndex;

  return state.spectrum[lowerIndex] +
    (state.spectrum[upperIndex] - state.spectrum[lowerIndex]) * mix;
}

function sampleWaveform(
  waveformData: Uint8Array,
  position: number,
  reverse: boolean,
): number {
  if (waveformData.length === 0) return 0;
  const samplePosition = reverse ? 1 - position : position;
  const index = clamp(
    Math.floor(samplePosition * (waveformData.length - 1)),
    0,
    waveformData.length - 1,
  );

  return (waveformData[index] - 128) / 128;
}

function ribbonOffset(
  config: RibbonConfig,
  position: number,
  height: number,
  state: VisualizerState,
  waveformData: Uint8Array,
  lower: boolean,
  variant: number,
): number {
  const localPosition = (position - config.center) / config.spread;
  if (Math.abs(localPosition) >= 1) return 0;

  const envelope = Math.pow(
    Math.cos(localPosition * Math.PI * 0.5),
    2.15,
  );
  const bandPosition = (localPosition + 1) * 0.5;
  const spectrumPosition = config.frequencyStart +
    (config.frequencyEnd - config.frequencyStart) *
      clamp(bandPosition + variant * 0.018, 0, 1);
  const spectrumValue = sampleSpectrum(state, spectrumPosition);
  const energy = state[config.energyBand];
  const direction = lower ? -1 : 1;
  const phase = config.phase + variant * 0.12;
  const movement =
    Math.sin(
      localPosition * config.detail * Math.PI +
        state.time * config.speed * TWO_PI +
        phase * TWO_PI,
    ) *
      0.16 +
    Math.sin(
      localPosition * (config.detail * 0.54 + 0.7) * Math.PI -
        state.time * config.speed * 0.63 * TWO_PI +
        phase * 3.7,
    ) *
      0.09;
  const waveform = sampleWaveform(waveformData, position, lower);
  const carrier = clamp(
    0.78 + movement * direction + waveform * (0.07 + state.treble * 0.05),
    0.46,
    1.18,
  );
  const signalStrength = 0.14 + spectrumValue * 0.94 + energy * 0.34;
  const beatScale = 1 + state.beatPulse * config.beatBoost;
  const sideScale = lower ? config.lowerScale : 1;

  return height *
    config.maxHeight *
    envelope *
    signalStrength *
    carrier *
    beatScale *
    sideScale;
}

function drawRibbonEdge(
  ctx: CanvasRenderingContext2D,
  config: RibbonConfig,
  width: number,
  height: number,
  centerY: number,
  state: VisualizerState,
  waveformData: Uint8Array,
  lower: boolean,
  scale: number,
  variant: number,
  alpha: number,
  pixelRatio: number,
): void {
  const start = Math.max(0, config.center - config.spread);
  const end = Math.min(1, config.center + config.spread);
  const segments = clamp(
    Math.round((end - start) * width / (6 * pixelRatio)),
    56,
    150,
  );

  ctx.beginPath();
  for (let index = 0; index <= segments; index += 1) {
    const position = start + (end - start) * (index / segments);
    const offset = ribbonOffset(
      config,
      position,
      height,
      state,
      waveformData,
      lower,
      variant,
    ) * scale;
    const y = centerY + (lower ? offset : -offset);
    if (index === 0) {
      ctx.moveTo(position * width, y);
    } else {
      ctx.lineTo(position * width, y);
    }
  }

  ctx.strokeStyle = rgba(config.color, alpha);
  ctx.lineWidth = (scale === 1 ? 1.05 : 0.52) * pixelRatio;
  ctx.shadowColor = rgba(config.color, 0.62);
  ctx.shadowBlur = (scale === 1 ? 11 + state.beatPulse * 13 : 4) *
    pixelRatio;
  ctx.stroke();
}

function drawRibbon(
  ctx: CanvasRenderingContext2D,
  config: RibbonConfig,
  width: number,
  height: number,
  centerY: number,
  state: VisualizerState,
  waveformData: Uint8Array,
  pixelRatio: number,
): void {
  const start = Math.max(0, config.center - config.spread);
  const end = Math.min(1, config.center + config.spread);
  const segments = clamp(
    Math.round((end - start) * width / (6 * pixelRatio)),
    56,
    150,
  );

  ctx.beginPath();
  for (let index = 0; index <= segments; index += 1) {
    const position = start + (end - start) * (index / segments);
    const offset = ribbonOffset(
      config,
      position,
      height,
      state,
      waveformData,
      false,
      0,
    );
    const y = centerY - offset;
    if (index === 0) {
      ctx.moveTo(position * width, y);
    } else {
      ctx.lineTo(position * width, y);
    }
  }

  for (let index = segments; index >= 0; index -= 1) {
    const position = start + (end - start) * (index / segments);
    const offset = ribbonOffset(
      config,
      position,
      height,
      state,
      waveformData,
      true,
      0,
    );
    ctx.lineTo(position * width, centerY + offset);
  }
  ctx.closePath();

  const fillGradient = ctx.createLinearGradient(
    start * width,
    centerY,
    end * width,
    centerY,
  );
  fillGradient.addColorStop(0, rgba(config.color, 0));
  fillGradient.addColorStop(0.18, rgba(config.color, config.fillAlpha * 0.55));
  fillGradient.addColorStop(0.5, rgba(config.color, config.fillAlpha));
  fillGradient.addColorStop(0.82, rgba(config.color, config.fillAlpha * 0.55));
  fillGradient.addColorStop(1, rgba(config.color, 0));
  ctx.fillStyle = fillGradient;
  ctx.shadowColor = rgba(config.color, 0.5);
  ctx.shadowBlur = (18 + state.beatPulse * 22) * pixelRatio;
  ctx.fill();

  drawRibbonEdge(
    ctx,
    config,
    width,
    height,
    centerY,
    state,
    waveformData,
    false,
    1,
    0,
    0.78,
    pixelRatio,
  );
  drawRibbonEdge(
    ctx,
    config,
    width,
    height,
    centerY,
    state,
    waveformData,
    true,
    1,
    0,
    0.56,
    pixelRatio,
  );

  for (let thread = 1; thread <= 2; thread += 1) {
    const scale = 1 - thread * 0.22;
    drawRibbonEdge(
      ctx,
      config,
      width,
      height,
      centerY,
      state,
      waveformData,
      false,
      scale,
      thread,
      0.21,
      pixelRatio,
    );
    drawRibbonEdge(
      ctx,
      config,
      width,
      height,
      centerY,
      state,
      waveformData,
      true,
      scale,
      -thread,
      0.15,
      pixelRatio,
    );
  }
}

function drawBackdrop(
  ctx: CanvasRenderingContext2D,
  width: number,
  height: number,
  centerY: number,
  state: VisualizerState,
  pixelRatio: number,
): void {
  const backdrop = ctx.createRadialGradient(
    width * 0.5,
    centerY,
    0,
    width * 0.5,
    centerY,
    Math.max(width, height) * 0.72,
  );
  backdrop.addColorStop(
    0,
    `rgba(10, 35, 62, ${0.28 + state.beatPulse * 0.12})`,
  );
  backdrop.addColorStop(0.42, 'rgba(5, 17, 36, 0.48)');
  backdrop.addColorStop(1, 'rgba(2, 5, 15, 0.96)');
  ctx.fillStyle = backdrop;
  ctx.fillRect(0, 0, width, height);

  ctx.strokeStyle = 'rgba(102, 214, 255, 0.035)';
  ctx.lineWidth = pixelRatio * 0.5;
  const gridGap = Math.max(28 * pixelRatio, height / 8);
  for (let y = centerY % gridGap; y < height; y += gridGap) {
    ctx.beginPath();
    ctx.moveTo(0, Math.round(y) + 0.5);
    ctx.lineTo(width, Math.round(y) + 0.5);
    ctx.stroke();
  }

  const vignette = ctx.createRadialGradient(
    width * 0.5,
    centerY,
    Math.min(width, height) * 0.2,
    width * 0.5,
    centerY,
    Math.max(width, height) * 0.72,
  );
  vignette.addColorStop(0, 'rgba(0, 0, 0, 0)');
  vignette.addColorStop(1, 'rgba(0, 0, 0, 0.48)');
  ctx.fillStyle = vignette;
  ctx.fillRect(0, 0, width, height);
}

function drawCoreGlow(
  ctx: CanvasRenderingContext2D,
  width: number,
  height: number,
  centerY: number,
  state: VisualizerState,
  pixelRatio: number,
): void {
  const bloomRadius = Math.min(width, height) *
    (0.08 + state.beatPulse * 0.16);
  const bloom = ctx.createRadialGradient(
    width * 0.51,
    centerY,
    0,
    width * 0.51,
    centerY,
    bloomRadius,
  );
  bloom.addColorStop(
    0,
    `rgba(211, 250, 255, ${0.12 + state.beatPulse * 0.5})`,
  );
  bloom.addColorStop(
    0.24,
    `rgba(35, 226, 255, ${0.08 + state.beatPulse * 0.2})`,
  );
  bloom.addColorStop(1, 'rgba(25, 134, 255, 0)');
  ctx.fillStyle = bloom;
  ctx.fillRect(
    width * 0.51 - bloomRadius,
    centerY - bloomRadius,
    bloomRadius * 2,
    bloomRadius * 2,
  );

  const baseline = ctx.createLinearGradient(0, centerY, width, centerY);
  baseline.addColorStop(0, 'rgba(43, 142, 255, 0)');
  baseline.addColorStop(0.13, 'rgba(43, 142, 255, 0.36)');
  baseline.addColorStop(0.34, 'rgba(89, 233, 255, 0.88)');
  baseline.addColorStop(0.53, 'rgba(246, 252, 255, 0.96)');
  baseline.addColorStop(0.7, 'rgba(255, 85, 171, 0.78)');
  baseline.addColorStop(0.88, 'rgba(255, 220, 71, 0.54)');
  baseline.addColorStop(1, 'rgba(255, 220, 71, 0)');
  ctx.beginPath();
  ctx.moveTo(width * 0.05, centerY);
  ctx.lineTo(width * 0.95, centerY);
  ctx.strokeStyle = baseline;
  ctx.lineWidth = (0.8 + state.beatPulse * 1.6) * pixelRatio;
  ctx.shadowColor = 'rgba(106, 239, 255, 0.9)';
  ctx.shadowBlur = (8 + state.beatPulse * 24) * pixelRatio;
  ctx.stroke();
}

function drawBeatSparks(
  ctx: CanvasRenderingContext2D,
  width: number,
  centerY: number,
  state: VisualizerState,
  pixelRatio: number,
): void {
  if (state.beatPulse < 0.025) return;

  for (let index = 0; index < 18; index += 1) {
    const seed = ((index * 47) % 101) / 101;
    const direction = index % 2 === 0 ? -1 : 1;
    const drift = Math.sin(state.time * (0.7 + seed) + index) * 0.008;
    const x = width * clamp(0.12 + seed * 0.76 + drift, 0.06, 0.94);
    const travel = (5 + seed * 24) * state.beatPulse * pixelRatio;
    const y = centerY + direction * travel;
    const radius = (0.45 + seed * 0.85) * pixelRatio;

    ctx.beginPath();
    ctx.arc(x, y, radius, 0, TWO_PI);
    ctx.fillStyle = index % 3 === 0
      ? `rgba(255, 86, 190, ${state.beatPulse * 0.58})`
      : `rgba(98, 232, 255, ${state.beatPulse * 0.52})`;
    ctx.shadowColor = ctx.fillStyle;
    ctx.shadowBlur = 8 * pixelRatio;
    ctx.fill();
  }
}

export function drawSciFiVisualizer(
  ctx: CanvasRenderingContext2D,
  canvas: HTMLCanvasElement,
  frequencyData: Uint8Array,
  waveformData: Uint8Array,
  state: VisualizerState,
  timestamp = performance.now(),
): void {
  const width = canvas.width;
  const height = canvas.height;
  if (width <= 0 || height <= 0) return;

  const deltaSeconds = state.lastTimestamp === 0
    ? 1 / 60
    : clamp((timestamp - state.lastTimestamp) / 1000, 1 / 240, 0.05);
  state.lastTimestamp = timestamp;
  state.time += deltaSeconds;
  updateAnalysis(frequencyData, state, deltaSeconds);

  const cssWidth = canvas.clientWidth || width;
  const pixelRatio = clamp(width / cssWidth, 1, 2);
  const centerY = height * 0.51;

  ctx.save();
  ctx.setTransform(1, 0, 0, 1, 0, 0);
  ctx.clearRect(0, 0, width, height);
  drawBackdrop(ctx, width, height, centerY, state, pixelRatio);

  ctx.globalCompositeOperation = 'lighter';
  drawCoreGlow(ctx, width, height, centerY, state, pixelRatio);
  for (const ribbon of RIBBONS) {
    drawRibbon(
      ctx,
      ribbon,
      width,
      height,
      centerY,
      state,
      waveformData,
      pixelRatio,
    );
  }
  drawCoreGlow(ctx, width, height, centerY, state, pixelRatio);
  drawBeatSparks(ctx, width, centerY, state, pixelRatio);

  ctx.globalCompositeOperation = 'source-over';
  ctx.restore();
}
