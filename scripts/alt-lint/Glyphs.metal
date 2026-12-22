#include <metal_stdlib>
using namespace metal;

// Five bits per scanline. 0–9 A–F, ㄱ through ㅎ, ㅏ through ㅣ.
constant uchar letters[40][7] = {
    {14,17,19,21,25,17,14}, {4,12,4,4,4,4,14},
    {14,17,1,2,4,8,31}, {30,1,1,14,1,1,30},
    {2,6,10,18,31,2,2}, {31,16,16,30,1,1,30},
    {6,8,16,30,17,17,14}, {31,1,2,4,8,8,8},
    {14,17,17,14,17,17,14}, {14,17,17,15,1,2,12},
    {14,17,17,31,17,17,17}, {30,17,17,30,17,17,30},
    {14,17,16,16,16,17,14}, {30,17,17,17,17,17,30},
    {31,16,16,30,16,16,31}, {31,16,16,30,16,16,16},
    {0,31,1,1,1,1,0}, {0,16,16,16,16,31,0},
    {0,31,16,16,16,31,0}, {0,31,1,31,16,31,0},
    {0,31,17,17,17,31,0}, {0,17,17,31,17,31,0},
    {0,4,4,4,10,17,0}, {0,14,17,17,17,14,0},
    {0,31,4,4,10,17,0}, {4,0,31,4,10,17,0},
    {0,31,1,31,1,1,0}, {0,31,16,31,16,31,0},
    {0,31,10,10,10,31,0}, {4,31,0,14,17,17,14},
    {8,8,8,15,8,8,8}, {8,8,15,8,15,8,8},
    {2,2,2,30,2,2,2}, {2,2,30,2,30,2,2},
    {0,0,4,4,4,31,0}, {0,0,10,10,10,31,0},
    {0,31,4,4,4,0,0}, {0,31,10,10,10,0,0},
    {0,0,0,31,0,0,0}, {4,4,4,4,4,4,4}
};

static uint shuffleBits(uint seed) {
    seed ^= seed >> 16;
    seed *= 0x7feb352du;
    seed ^= seed >> 15;
    seed *= 0x846ca68bu;
    return seed ^ (seed >> 16);
}

static float unitRand(uint seed) {
    return float(shuffleBits(seed) >> 8) * (1.0f / 16777216.0f);
}

// Screen-space streamlines. Neighbours share the slow bends. Each glyph
// samples the curve once at its centre, keeping the type upright.
static float bend(float x, float y) {
    return 6.5f * sin(0.098f*y + 0.05f*x + 0.39f*sin(0.05f*y))
         +  2.3f * sin(0.23f*y - 0.10f*x)
         +  0.95f * sin(0.45f*y + 0.13f*x);
}

// One thread per cell. The incoming depth-resolved plane contains only
// probabilities. No pixels from that plane are ever added to the artwork.
kernel void glyphStudy(device const uchar4 *plane [[buffer(0)]],
                       device uchar *alpha [[buffer(1)]],
                       constant uint4 &config [[buffer(2)]],
                       uint2 cell [[thread_position_in_grid]]) {
    const uint width = config.x, height = config.y, variant = config.w;
    const float seconds = float(config.z) / 30;
    const uint lane = cell.x;
    const float direction = lane % 2 == 0 ? 1 : -1;
    const float speed = 4.2f + 2.6f * unitRand(lane + 712);
    const float travel = seconds * speed + 8 * unitRand(lane + 310);
    const float shift = variant == 2 ? 0 : direction * (variant == 1 ? floor(travel) : travel);
    const int row = int(cell.y) - int(floor(shift));
    const float v = float(cell.y) + 0.5f + fract(shift);
    const int x = int(round(7 * (float(lane) + 0.5f) + bend(float(lane), v)));
    const int y = int(round(9 * v));
    if (x < 2 || x + 3 > int(width) || y < 3 || y + 4 > int(height)) return;

    const float density = float(plane[uint(y)*width + uint(x)].r) / 255;
    if (density == 0) return;
    const uint seed = lane * 234781u + uint(row) * 31337u;
    float threshold = unitRand(seed + 88);
    uint tick;
    if (variant == 2) {
        // A travelling activation front per lane. The same sign stays
        // on as its neighbours light up, until this pulse has passed.
        const float period = 6 + 3 * unitRand(lane + 111);
        const float wave = (travel + 512 - direction * float(row)) / period;
        threshold = fract(wave);
        tick = uint(floor(wave));
    } else if (variant == 1) {
        tick = uint(floor(travel));
    } else {
        tick = uint(floor(seconds * 1.18f + unitRand(seed + 37)));
    }
    if (threshold >= min(0.94f, density)) return;
    // Consecutive ticks always advance within the 40-symbol set.
    const uint symbol = (shuffleBits(seed + 33) % 40 + 17 * tick) % 40;
    for (int j = 0; j != 7; ++j) {
        uchar bits = letters[symbol][j];
        for (int i = 0; i != 5; ++i) {
            if ((bits & (16 >> i)) != 0) {
                alpha[uint(y - 3 + j)*width + uint(x - 2 + i)] = 255;
            }
        }
    }
}
