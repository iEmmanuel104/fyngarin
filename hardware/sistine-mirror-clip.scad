// Fyngarin — Sistine-style mirror clip for a MacBook lid (parametric).
// Clips over the top edge of the display lid and holds a mirror in front of the
// webcam, angled so the camera looks down across the screen.
// Measure your lid and adjust the parameters, then render (F6) and export STL.
// Print in PETG/PLA, 0.2 mm layers, clip lying on its side, no supports needed
// for the clip; the mirror arm may need supports depending on `mirror_angle`.

/* [Lid] */
lid_thickness   = 6.2;   // mm, measured at the top edge (MacBook Pro 14": measure yours)
clip_depth_back = 14;    // how far the clip reaches down the back of the lid
clip_depth_front= 5.5;   // how far it reaches down the front bezel (must not cover the camera!)
clip_width      = 26;    // along the lid edge
wall            = 1.8;
grip            = 0.3;   // interference for a snug fit (reduce if it's too tight)

/* [Mirror] */
mirror_d        = 30;    // mirror diameter (convex blind-spot mirrors: 30–40 mm)
mirror_t        = 2.0;   // mirror thickness
mirror_angle    = 45;    // degrees from the screen plane; 40–50 typical
arm_length      = 16;    // distance from lid front face to mirror centre
arm_height      = 6;     // mirror centre below the top edge (≈ camera height in the bezel)

$fn = 64;

module clip() {
    inner = lid_thickness - grip;
    difference() {
        translate([-clip_width/2, -wall, -clip_depth_back])
            cube([clip_width, inner + 2*wall, clip_depth_back + wall]);
        // lid slot
        translate([-clip_width/2 - 1, 0, -clip_depth_back - 1])
            cube([clip_width + 2, inner, clip_depth_back + 1]);
        // shorten the front (screen side) leg so it stays above the camera
        translate([-clip_width/2 - 1, -wall - 1, -clip_depth_back - 1])
            cube([clip_width + 2, wall + 1.01, clip_depth_back - clip_depth_front + 1]);
    }
}

module mirror_cup() {
    difference() {
        cylinder(d = mirror_d + 2*wall, h = mirror_t + wall);
        translate([0, 0, wall]) cylinder(d = mirror_d + 0.4, h = mirror_t + 1);
        // finger notch to pop the mirror out
        translate([mirror_d/2 - 2, -3, wall]) cube([wall + 4, 6, mirror_t + 1]);
    }
}

module arm() {
    // Two side rails from the clip top to the mirror cup so the camera's view stays clear.
    for (s = [-1, 1])
        hull() {
            translate([s * (clip_width/2 - wall/2), -wall/2, wall/2]) cube([wall, wall, wall], center = true);
            translate([s * (mirror_d/2 + wall/2), -arm_length, -arm_height]) cube([wall, wall, wall], center = true);
        }
}

clip();
arm();
// Mirror faces the screen (front, -y), tilted down by mirror_angle.
translate([0, -arm_length, -arm_height])
    rotate([90 - mirror_angle, 0, 0])
        translate([0, 0, -(mirror_t + wall)/2]) mirror_cup();
