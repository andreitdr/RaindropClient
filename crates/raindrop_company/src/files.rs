//! A picture and a sound, made as they are needed.

/// The sun going down behind hills, as a PNG.
pub fn picture(width: u32, height: u32) -> Vec<u8> {
    let (w, h) = (width as f32, height as f32);
    let mut pixels = Vec::with_capacity((width * height * 3) as usize);
    for y in 0..height {
        for x in 0..width {
            let (across, down) = (x as f32 / w, y as f32 / h);
            let to_sun = ((across - 0.68) * w / h).hypot(down - 0.52);
            let near = 0.72 + 0.07 * (across * 7.).sin() + 0.02 * (across * 23.).sin();
            let far = 0.6 + 0.05 * (across * 5. + 1.).cos();
            let color = if down > near {
                [38., 45., 74.]
            } else if down > far {
                [84., 74., 118.]
            } else if to_sun < 0.09 {
                [255., 236., 196.]
            } else {
                let glow = (1. - to_sun).max(0.).powi(2);
                [70. + 185. * glow, 92. + 90. * glow, 150. - 20. * glow]
            };
            pixels.extend(color.map(|part: f32| part.clamp(0., 255.) as u8));
        }
    }
    let mut bytes = Vec::new();
    let mut encoder = png::Encoder::new(&mut bytes, width, height);
    encoder.set_color(png::ColorType::Rgb);
    let mut writer = encoder.write_header().expect("a picture");
    writer.write_image_data(&pixels).expect("its pixels");
    writer.finish().expect("its end");
    bytes
}

/// A bell that rings for this long, as a WAV.
pub fn sound(seconds: u32) -> Vec<u8> {
    const RATE: u32 = 22_050;
    let samples = seconds * RATE;
    let length = samples * 2;
    let mut bytes = Vec::with_capacity(length as usize + 44);
    bytes.extend(b"RIFF");
    bytes.extend((length + 36).to_le_bytes());
    bytes.extend(b"WAVEfmt ");
    bytes.extend(16u32.to_le_bytes());
    // Plain samples, in one channel.
    bytes.extend([1u8, 0, 1, 0]);
    bytes.extend(RATE.to_le_bytes());
    bytes.extend((RATE * 2).to_le_bytes());
    bytes.extend([2u8, 0, 16, 0]);
    bytes.extend(b"data");
    bytes.extend(length.to_le_bytes());
    for sample in 0..samples {
        let at = sample as f32 / RATE as f32;
        let tone = |pitch: f32| (at * pitch * std::f32::consts::TAU).sin();
        let ring = (tone(660.) + 0.5 * tone(1320.) + 0.25 * tone(1980.)) * (-2. * (at % 1.5)).exp();
        bytes.extend(((ring * 9000.) as i16).to_le_bytes());
    }
    bytes
}
