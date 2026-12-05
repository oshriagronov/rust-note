use crate::{
    ink::{InkPaths, InkPoint, MAX_RENDER_POINTS},
    storage::StoreError,
};

pub(crate) type Point = [f64; 2];

pub(crate) fn segments(points: &[Point]) -> impl Iterator<Item = (Point, Point)> {
    points
        .iter()
        .copied()
        .zip(points.iter().skip(1).copied().chain(points.last().copied()))
}

pub(crate) fn remaining(
    paths: &[Vec<InkPoint>],
    offset: Point,
    sweep: &[(Point, Point)],
    radius: f64,
) -> Result<Option<InkPaths>, StoreError> {
    let mut changed = false;
    let mut result = Vec::new();
    let mut cuts = Vec::new();
    let mut point_count = 0;
    for path in paths {
        let mut run = Vec::new();
        for (a, b) in path.iter().zip(path.iter().skip(1).chain(path.last())) {
            cuts.clear();
            cuts.extend(sweep.iter().filter_map(|&(c, d)| {
                capsule_interval(*a, *b, offset, c, d, radius + a.radius.max(b.radius))
            }));
            cuts.sort_unstable_by(|a, b| a[0].total_cmp(&b[0]));
            let mut cursor: f64 = 0.0;
            for &[start, end] in &cuts {
                if end <= cursor || start >= 1.0 {
                    continue;
                }
                changed = true;
                if start > cursor {
                    append_piece(&mut run, a.lerp(*b, cursor), a.lerp(*b, start));
                }
                finish_run(&mut result, &mut run, &mut point_count)?;
                cursor = cursor.max(end);
            }
            if cursor < 1.0 {
                append_piece(&mut run, a.lerp(*b, cursor), *b);
            }
        }
        finish_run(&mut result, &mut run, &mut point_count)?;
    }
    Ok(changed.then_some(result))
}

fn finish_run(
    result: &mut InkPaths,
    run: &mut Vec<InkPoint>,
    count: &mut usize,
) -> Result<(), StoreError> {
    if !run.is_empty() {
        *count += run.len();
        if *count > MAX_RENDER_POINTS {
            return Err(StoreError::Size);
        }
        result.push(std::mem::take(run));
    }
    Ok(())
}

fn append_piece(run: &mut Vec<InkPoint>, a: InkPoint, b: InkPoint) {
    for point in [a, b] {
        if run.last() != Some(&point) {
            run.push(point);
        }
    }
}

fn capsule_interval(
    a: InkPoint,
    b: InkPoint,
    [dx, dy]: Point,
    c: Point,
    d: Point,
    radius: f64,
) -> Option<Point> {
    let a = [a.x + dx, a.y + dy];
    let b = [b.x + dx, b.y + dy];
    if (0..2).any(|i| {
        a[i].min(b[i]) > c[i].max(d[i]) + radius || c[i].min(d[i]) > a[i].max(b[i]) + radius
    }) {
        return None;
    }
    let v = [b[0] - a[0], b[1] - a[1]];
    let axis = [d[0] - c[0], d[1] - c[1]];
    let length = axis[0].hypot(axis[1]);
    let start = [a[0] - c[0], a[1] - c[1]];
    let first = disk_interval(start, v, radius);
    if length == 0.0 {
        return first;
    }
    let unit = [axis[0] / length, axis[1] / length];
    let normal = [-unit[1], unit[0]];
    let mut strip = [0.0, 1.0];
    let hits_strip = clip_axis(&mut strip, dot(start, unit), dot(v, unit), [0.0, length])
        && clip_axis(
            &mut strip,
            dot(start, normal),
            dot(v, normal),
            [-radius, radius],
        );
    let last = disk_interval([a[0] - d[0], a[1] - d[1]], v, radius);
    // A capsule is convex, so the disk and strip hits form one interval.
    [first, hits_strip.then_some(strip), last]
        .into_iter()
        .flatten()
        .reduce(|a, b| [a[0].min(b[0]), a[1].max(b[1])])
}

fn dot(a: Point, b: Point) -> f64 {
    a[0] * b[0] + a[1] * b[1]
}

fn disk_interval(start: Point, v: Point, radius: f64) -> Option<Point> {
    let speed = dot(v, v);
    let distance = dot(start, start) - radius * radius;
    if speed == 0.0 {
        return (distance <= 0.0).then_some([0.0, 1.0]);
    }
    let projection = dot(start, v);
    let discriminant = projection * projection - speed * distance;
    if discriminant < 0.0 {
        return None;
    }
    let root = discriminant.sqrt();
    let low = ((-projection - root) / speed).max(0.0);
    let high = ((-projection + root) / speed).min(1.0);
    (low < high).then_some([low, high])
}

fn clip_axis(interval: &mut Point, start: f64, delta: f64, [min, max]: Point) -> bool {
    if delta == 0.0 {
        return (min..=max).contains(&start);
    }
    let a = (min - start) / delta;
    let b = (max - start) / delta;
    interval[0] = interval[0].max(a.min(b));
    interval[1] = interval[1].min(a.max(b));
    interval[0] < interval[1]
}
