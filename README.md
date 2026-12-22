# font-zy

<img width="1200" height="280" alt="Title" src="title-splash.bmp" />

Blazing fast single-threaded CPU font rasterizer written in zig.

The project started as an experimentation with a a little idea I had to accelerate path raster/fill without relying on explicitly written SIMD intrinsics.<br>
From there it grew to be a full font parser/renderer with some basic safety checks and more thoughtfull handling of user provided data.<br>
For now it only handles TrueType format and lacks the support of OpenType fonts.

The parser started as a stripped-down version of Andrew Kelley's [TrueType](https://codeberg.org/andrewrk/TrueType/src/branch/main), which was originally a port of [stb_truetype](https://github.com/nothings/stb/blob/master/stb_truetype.h).

The core technique comes from [font-rs](https://github.com/raphlinus/font-rs), explained here in the author's [post](https://medium.com/@raphlinus/inside-the-fastest-font-renderer-in-the-world-75ae5270c445).<br>
Other fast renderers also inspired this project, such as [fontdue](https://github.com/mooman219/fontdue/tree/master) and [titanf](https://github.com/Hoteira/titanf).

## How to import

Requires zig 0.17

```bash
zig fetch --save git+https://github.com/Youssef-Afella/font-zy
```

## Example

A minimal implementation with proper sub-pixel handling exists in the `example` folder. To run it:

```bash
zig build example
```

## TODOs

- Eliminate TODOs
- OpenType support (priority)
- Kerning
- Shaping (maybe)
- Extra features (SDF, Atlas ...)

## Performance

To run the benchmark provided in the repo:

```bash
zig build bench -Doptimize=fast -- <size> <character>
```

[fontdue](https://github.com/mooman219/fontdue/tree/master) was the fastest lib I could find, so I benchmarked against it **(the fontdue benchmark draft is provided in the repo)**.<br>
Benchmarks were run on an AMD Zen 3 (Cezanne) laptop CPU at 3.2GHz with native CPU as target.

The advantage of font-zy technic shows strongly in very big sizes but since no one is realistically gonna render text at 300px/em, I divided the benchmark results into two charts: below 100px/em and above it.

The benchmark only tests the character 'g' from Roboto-Regular. Results at small sizes (<40px/em) can differ from machine to machine, but the lead at large sizes is very clear.

<img width="1448" height="559" alt="Pic 1" src="https://github.com/user-attachments/assets/eac91b41-87c5-4238-afcd-b19c9ecbef2f" />

<img width="1421" height="590" alt="Pic 2" src="https://github.com/user-attachments/assets/4e685703-69e0-4cf3-bce1-a52a3f3f01de" />

## How it works

- **Path raster:** a traversal algorithm similar to [Fast Voxel Traversal](http://www.cse.yorku.ca/~amana/research/grid.pdf).
Optimized to use the minimum possible instructions (at least in the zig code).

- **Raster buffers:** One for the final bitmap(u8), and two processing buffers(u8, f32):
  - One is used for area accumulation (f32) and the other (u8) is used to flag the pixels touched by the path raster.
  - The flag buffer is good for two reasons: first we don't need to zero out any buffer other than the flag one (which is x4 smaller than f32 one). Second, since path data is sparse we can accelerate accumulation step by reading multiple bytes from the flag buffer as a single value and compair it with 0 so we could know if a large chunk has a constant coverage and we can just reuse previous result we had in the last iteration.
  - Other advantage of having separate processing buffers is avoiding any bound checks/clamp, we can just over allocate bigger buffers with enough padding since we already know the worst case scenarios of the path rasterizer.
