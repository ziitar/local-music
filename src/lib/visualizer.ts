const SPECTRUM_POINT_COUNT = 128;
const TWO_PI = Math.PI * 2;
const MAX_RIBBON_SEGMENTS = 112;
const SURFACE_DENSITY_BANDS = 9;

type EnergyBand = 'bass' | 'mid' | 'treble';

interface RibbonConfig {
  color: readonly [number, number, number];
  fillColor: readonly [number, number, number];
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
  spectrumScratch: Float32Array;
  ribbonOffsets: Float32Array;
}

const RIBBONS: readonly RibbonConfig[] = [
  {
    color: [30, 105, 255],
    fillColor: [82, 112, 255],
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
    fillAlpha: 0.13,
  },
  {
    color: [0, 226, 255],
    fillColor: [55, 218, 232],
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
    fillAlpha: 0.12,
  },
  {
    color: [35, 255, 218],
    fillColor: [74, 238, 194],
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
    fillAlpha: 0.105,
  },
  {
    color: [126, 77, 255],
    fillColor: [169, 91, 245],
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
    fillAlpha: 0.115,
  },
  {
    color: [242, 67, 210],
    fillColor: [255, 101, 174],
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
    fillAlpha: 0.1,
  },
  {
    color: [255, 65, 105],
    fillColor: [255, 112, 82],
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
    fillAlpha: 0.095,
  },
  {
    color: [255, 205, 58],
    fillColor: [255, 174, 74],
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
    fillAlpha: 0.085,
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
    spectrumScratch: new Float32Array(SPECTRUM_POINT_COUNT),
    ribbonOffsets: new Float32Array(MAX_RIBBON_SEGMENTS + 1),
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

    state.spectrumScratch[index] = currentValue +
      (noiseGatedValue - currentValue) * smoothing;
  }

  for (let index = 0; index < state.spectrum.length; index += 1) {
    const twoBefore = state.spectrumScratch[Math.max(0, index - 2)];
    const oneBefore = state.spectrumScratch[Math.max(0, index - 1)];
    const current = state.spectrumScratch[index];
    const oneAfter = state.spectrumScratch[
      Math.min(state.spectrum.length - 1, index + 1)
    ];
    const twoAfter = state.spectrumScratch[
      Math.min(state.spectrum.length - 1, index + 2)
    ];

    state.spectrum[index] = (
      twoBefore +
      oneBefore * 2 +
      current * 3 +
      oneAfter * 2 +
      twoAfter
    ) / 9;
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
      bandPosition;
  const spectrumValue = sampleSpectrum(state, spectrumPosition);
  const energy = state[config.energyBand];
  const direction = lower ? -1 : 1;
  const phase = config.phase;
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
    0.82 + movement * direction + waveform * (0.018 + state.treble * 0.012),
    0.52,
    1.16,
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

function mixedRgba(
  from: readonly [number, number, number],
  to: readonly [number, number, number],
  amount: number,
  alpha: number,
): string {
  const red = Math.round(from[0] + (to[0] - from[0]) * amount);
  const green = Math.round(from[1] + (to[1] - from[1]) * amount);
  const blue = Math.round(from[2] + (to[2] - from[2]) * amount);
  return `rgba(${red},${green},${blue},${alpha})`;
}

function sampleRibbonOffsets(
  config: RibbonConfig,
  height: number,
  state: VisualizerState,
  waveformData: Uint8Array,
  lower: boolean,
  start: number,
  end: number,
  segments: number,
): void {
  for (let index = 0; index <= segments; index += 1) {
    const position = start + (end - start) * (index / segments);
    state.ribbonOffsets[index] = ribbonOffset(
      config,
      position,
      height,
      state,
      waveformData,
      lower,
    );
  }
}

function traceSampledRibbonEdge(
  ctx: CanvasRenderingContext2D,
  width: number,
  centerY: number,
  offsets: Float32Array,
  start: number,
  end: number,
  segments: number,
  lower: boolean,
  scale: number,
  reverse: boolean,
): void {
  const firstIndex = reverse ? segments : 0;
  let position = start + (end - start) * (firstIndex / segments);
  let previousX = position * width;
  let previousY = centerY +
    (lower ? offsets[firstIndex] * scale : -offsets[firstIndex] * scale);
  ctx.moveTo(previousX, previousY);

  for (let step = 1; step <= segments; step += 1) {
    const index = reverse ? segments - step : step;
    position = start + (end - start) * (index / segments);
    const x = position * width;
    const y = centerY +
      (lower ? offsets[index] * scale : -offsets[index] * scale);
    const middleX = (previousX + x) * 0.5;
    const middleY = (previousY + y) * 0.5;

    ctx.quadraticCurveTo(previousX, previousY, middleX, middleY);
    previousX = x;
    previousY = y;
  }
  ctx.lineTo(previousX, previousY);
}

function drawRibbonSurfaceSide(
  ctx: CanvasRenderingContext2D,
  config: RibbonConfig,
  width: number,
  height: number,
  centerY: number,
  state: VisualizerState,
  waveformData: Uint8Array,
  lower: boolean,
  pixelRatio: number,
): void {
  const start = Math.max(0, config.center - config.spread);
  const end = Math.min(1, config.center + config.spread);
  const segments = clamp(
    Math.round((end - start) * width / (7 * pixelRatio)),
    48,
    MAX_RIBBON_SEGMENTS,
  );
  sampleRibbonOffsets(
    config,
    height,
    state,
    waveformData,
    lower,
    start,
    end,
    segments,
  );

  ctx.shadowBlur = 0;
  for (let band = 0; band < SURFACE_DENSITY_BANDS; band += 1) {
    const innerProgress = band / SURFACE_DENSITY_BANDS;
    const outerProgress = (band + 1) / SURFACE_DENSITY_BANDS;
    const innerScale = 1 - Math.pow(1 - innerProgress, 1.55);
    const outerScale = 1 - Math.pow(1 - outerProgress, 1.55);
    const density = Math.pow((innerScale + outerScale) * 0.5, 2.15);
    const alpha = config.fillAlpha * (0.18 + density * 1.45);
    const colorMix = 0.08 + density * 0.82;

    ctx.beginPath();
    traceSampledRibbonEdge(
      ctx,
      width,
      centerY,
      state.ribbonOffsets,
      start,
      end,
      segments,
      lower,
      outerScale,
      false,
    );
    traceSampledRibbonEdge(
      ctx,
      width,
      centerY,
      state.ribbonOffsets,
      start,
      end,
      segments,
      lower,
      innerScale,
      true,
    );
    ctx.closePath();
    ctx.fillStyle = mixedRgba(
      config.fillColor,
      config.color,
      colorMix,
      alpha,
    );
    ctx.fill();
  }

  ctx.beginPath();
  traceSampledRibbonEdge(
    ctx,
    width,
    centerY,
    state.ribbonOffsets,
    start,
    end,
    segments,
    lower,
    1,
    false,
  );
  ctx.lineCap = 'round';
  ctx.lineJoin = 'round';

  ctx.strokeStyle = rgba(config.color, lower ? 0.03 : 0.034);
  ctx.lineWidth = 4.8 * pixelRatio;
  ctx.shadowBlur = 0;
  ctx.stroke();

  ctx.strokeStyle = rgba(config.color, lower ? 0.075 : 0.09);
  ctx.lineWidth = 2.3 * pixelRatio;
  ctx.stroke();

  ctx.strokeStyle = rgba(config.color, lower ? 0.44 : 0.5);
  ctx.lineWidth = 0.92 * pixelRatio;
  ctx.shadowColor = rgba(config.color, 0.42);
  ctx.shadowBlur = (4 + state.beatPulse * 4) * pixelRatio;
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
  drawRibbonSurfaceSide(
    ctx,
    config,
    width,
    height,
    centerY,
    state,
    waveformData,
    false,
    pixelRatio,
  );
  drawRibbonSurfaceSide(
    ctx,
    config,
    width,
    height,
    centerY,
    state,
    waveformData,
    true,
    pixelRatio,
  );
}

function drawBaseline(
  ctx: CanvasRenderingContext2D,
  width: number,
  centerY: number,
  pixelRatio: number,
): void {
  const baseline = ctx.createLinearGradient(0, centerY, width, centerY);
  baseline.addColorStop(0, 'rgba(43, 142, 255, 0)');
  baseline.addColorStop(0.13, 'rgba(43, 142, 255, 0.25)');
  baseline.addColorStop(0.34, 'rgba(74, 218, 238, 0.56)');
  baseline.addColorStop(0.53, 'rgba(164, 91, 236, 0.58)');
  baseline.addColorStop(0.7, 'rgba(255, 104, 165, 0.52)');
  baseline.addColorStop(0.88, 'rgba(255, 190, 73, 0.38)');
  baseline.addColorStop(1, 'rgba(255, 220, 71, 0)');
  ctx.beginPath();
  ctx.moveTo(width * 0.05, centerY);
  ctx.lineTo(width * 0.95, centerY);
  ctx.strokeStyle = baseline;
  ctx.lineWidth = 0.72 * pixelRatio;
  ctx.lineCap = 'round';
  ctx.shadowColor = 'rgba(115, 205, 238, 0.36)';
  ctx.shadowBlur = 3.5 * pixelRatio;
  ctx.stroke();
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
  ctx.globalCompositeOperation = 'source-over';
  ctx.clearRect(0, 0, width, height);

  ctx.globalCompositeOperation = 'lighter';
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
  drawBaseline(ctx, width, centerY, pixelRatio);

  ctx.globalCompositeOperation = 'source-over';
  ctx.restore();
}
