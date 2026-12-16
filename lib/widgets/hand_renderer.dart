part of 'animated_hand.dart';

class _HandScene {
  _HandScene({required this.mesh, required this.size, required this.bends});

  final _HandMesh mesh;
  final Size size;
  final List<double> bends;

  late final _HandCamera _camera = _HandCamera(size, mesh);
  late final List<_BonePose> _bones = _poseBones();
  late final List<_ScreenVertex> vertices = [
    for (final vertex in mesh.vertices) _skin(vertex),
  ];
  late final List<_MeshFace> faces = [
    // The left-hand reflection restores the source mesh's winding.
    for (final face in mesh.faces)
      if (_side(
            vertices[face.a].point,
            vertices[face.b].point,
            vertices[face.c].point,
          ) >
          0.001)
        face,
  ]..sort((a, b) => _depth(a).compareTo(_depth(b)));

  List<_BonePose> _poseBones() {
    final bones = List<_BonePose>.filled(
      mesh.joints.length,
      const _BonePose.rest(),
    );
    for (var finger = 0; finger < _fingerBones.length; finger++) {
      final flex = (bends[finger] / 90).clamp(0.0, 1.0);
      if (flex == 0) continue;
      final chain = _fingerBones[finger];
      final thumb = finger == 0;
      // Estimate joint flexion from the glove's single sensor per digit.
      final jointAngles = thumb
          ? const [0.24, 0.73, 0.67]
          : const [0.97, 1.30, 0.64];
      var pose = const _BonePose.rest();
      for (var joint = 0; joint < jointAngles.length; joint++) {
        final pivot = mesh.joints[chain[joint]];
        final towardTip = mesh.joints[chain[joint + 1]] - pivot;
        final hinge = _Point3(-towardTip.y, towardTip.x, 0).unit;
        var rotation = _Rotation.about(hinge, flex * jointAngles[joint]);
        if (thumb && joint == 0) {
          final opposition = _Rotation.about(
            const _Point3(0, 0, 1),
            flex * 0.75,
          );
          rotation = opposition * rotation;
        }
        pose = pose.around(pivot, rotation);
        bones[chain[joint]] = pose;
      }
      bones[chain.last] = pose;
    }
    return bones;
  }

  _ScreenVertex _skin(_MeshVertex vertex) {
    var position = const _Point3.zero();
    var normal = const _Point3.zero();
    for (final influence in vertex.influences) {
      final pose = _bones[influence.bone];
      position = position + pose.apply(vertex.position) * influence.weight;
      normal = normal + pose.rotation.apply(vertex.normal) * influence.weight;
    }
    final viewed = _HandCamera.view(position);
    return _ScreenVertex(
      _camera.project(viewed),
      viewed.z,
      _HandCamera.view(normal.unit),
    );
  }

  double _depth(_MeshFace face) =>
      vertices[face.a].depth + vertices[face.b].depth + vertices[face.c].depth;

  int? fingerAt(Offset point) {
    for (final face in faces.reversed) {
      final a = vertices[face.a].point;
      final b = vertices[face.b].point;
      final c = vertices[face.c].point;
      if (_contains(a, b, c, point)) return face.finger;
    }
    return null;
  }

  Offset? focusPoint(int finger) {
    final chain = _fingerBones[finger];
    for (var joint = chain.length - 2; joint >= 0; joint--) {
      final bone = chain[joint];
      final base = _bones[bone].apply(mesh.joints[bone]);
      final next = chain[joint + 1];
      final tip = _bones[next].apply(mesh.joints[next]);
      final point = _camera.project(_HandCamera.view((base + tip) * 0.5));
      if (fingerAt(point) == finger) return point;
    }
    return null;
  }

  static bool _contains(Offset a, Offset b, Offset c, Offset point) {
    if (_side(a, b, c).abs() < 0.001) return false;
    final first = _side(a, b, point);
    final second = _side(b, c, point);
    final third = _side(c, a, point);
    return (first >= 0 && second >= 0 && third >= 0) ||
        (first <= 0 && second <= 0 && third <= 0);
  }

  static double _side(Offset a, Offset b, Offset point) =>
      (b.dx - a.dx) * (point.dy - a.dy) - (b.dy - a.dy) * (point.dx - a.dx);

  bool matches(_HandScene other) =>
      identical(mesh, other.mesh) &&
      size == other.size &&
      listEquals(bends, other.bends);
}

class _HandCamera {
  _HandCamera(Size size, _HandMesh mesh)
    : _origin = size.center(Offset.zero),
      _center = mesh.restBounds.center,
      _scale = math.min(
        size.width / (mesh.restBounds.width + 44),
        size.height / (mesh.restBounds.height + 31),
      );

  final Offset _origin;
  final Offset _center;
  final double _scale;

  // Reflect the entire posed model into a left hand, including normals and
  // hit targets. Sensor order stays thumb, index, middle, ring and pinky.
  static _Point3 view(_Point3 point) {
    const yawSin = -0.12;
    const yawCos = 0.99277;
    const pitchSin = -0.11;
    const pitchCos = 0.99393;
    final x = point.x * yawCos + point.z * yawSin;
    final z = point.z * yawCos - point.x * yawSin;
    return _Point3(
      -x,
      point.y * pitchCos - z * pitchSin,
      point.y * pitchSin + z * pitchCos,
    );
  }

  static Offset _perspective(_Point3 point) =>
      Offset(point.x, point.y) * (620 / (620 - point.z));

  static Rect bounds(List<_MeshVertex> vertices) {
    var minX = double.infinity, minY = double.infinity;
    var maxX = double.negativeInfinity, maxY = double.negativeInfinity;
    for (final vertex in vertices) {
      final point = _perspective(view(vertex.position));
      minX = math.min(minX, point.dx);
      minY = math.min(minY, point.dy);
      maxX = math.max(maxX, point.dx);
      maxY = math.max(maxY, point.dy);
    }
    return Rect.fromLTRB(minX, minY, maxX, maxY);
  }

  Offset project(_Point3 viewed) =>
      _origin + (_perspective(viewed) - _center) * _scale;
}

class _HandPainter extends CustomPainter {
  _HandPainter({
    required this.scene,
    required this.colors,
    required this.hasSignal,
    required this.selectedFinger,
  });

  final _HandScene scene;
  final ColorScheme colors;
  final bool hasSignal;
  final int? selectedFinger;

  static const _light = _Point3(-0.39, -0.46, 0.795);
  static const _halfway = _Point3(-0.205, -0.242, 0.948);

  @override
  void paint(Canvas canvas, Size size) {
    final shadow = Rect.fromCenter(
      center: Offset(size.width * 0.52, size.height * 0.929),
      width: size.shortestSide * 0.40,
      height: size.shortestSide * 0.084,
    );
    canvas.drawOval(
      shadow,
      Paint()
        ..shader = RadialGradient(
          colors: [
            colors.shadow.withValues(
              alpha: colors.brightness == Brightness.dark ? 0.48 : 0.15,
            ),
            Colors.transparent,
          ],
        ).createShader(shadow),
    );

    final palette = [
      for (var i = 0; i < scene.vertices.length; i++)
        _shade(scene.vertices[i].normal, scene.mesh.vertices[i]),
    ];
    final points = <Offset>[];
    final inks = <Color>[];
    final coordinates = <Offset>[];
    for (final face in scene.faces) {
      points.addAll([
        scene.vertices[face.a].point,
        scene.vertices[face.b].point,
        scene.vertices[face.c].point,
      ]);
      inks.addAll([palette[face.a], palette[face.b], palette[face.c]]);
      coordinates.addAll([
        scene.mesh.vertices[face.a].texture,
        scene.mesh.vertices[face.b].texture,
        scene.mesh.vertices[face.c].texture,
      ]);
    }
    canvas.drawVertices(
      ui.Vertices(
        ui.VertexMode.triangles,
        points,
        colors: inks,
        textureCoordinates: coordinates,
      ),
      BlendMode.modulate,
      Paint()
        ..isAntiAlias = true
        ..filterQuality = FilterQuality.medium
        ..shader = ui.ImageShader(
          scene.mesh.texture,
          TileMode.clamp,
          TileMode.clamp,
          Float64List.fromList([
            1,
            0,
            0,
            0,
            0,
            1,
            0,
            0,
            0,
            0,
            1,
            0,
            0,
            0,
            0,
            1,
          ]),
        ),
    );

    if (selectedFinger case final finger?) {
      if (scene.focusPoint(finger) case final point?) {
        canvas.drawCircle(point, 4.6, Paint()..color = const Color(0xA6291B16));
        canvas.drawCircle(point, 2.6, Paint()..color = const Color(0xFFFFF2E8));
      }
    }
  }

  Color _shade(_Point3 normal, _MeshVertex vertex) {
    final light = normal.dot(_light).clamp(0.0, 1.0);
    // Warm fill and a broad key light preserve skin detail in the shadows.
    final material = Color.lerp(
      const Color(0xFF9C8980),
      const Color(0xFFFFFBF7),
      0.24 + light * 0.76,
    )!;
    final sheen = math.pow(normal.dot(_halfway).clamp(0.0, 1.0), 19);
    final lit = Color.lerp(
      material,
      Colors.white,
      (0.10 + vertex.nail * 0.12) * sheen,
    )!;
    final base = hasSignal
        ? lit
        : Color.lerp(lit, const Color(0xFFBDA998), 0.20)!;
    final fade = ((scene.mesh.wristEnd - vertex.position.y) / 11).clamp(
      0.0,
      1.0,
    );
    return base.withValues(alpha: fade);
  }

  @override
  bool shouldRepaint(covariant _HandPainter oldDelegate) =>
      !scene.matches(oldDelegate.scene) ||
      colors != oldDelegate.colors ||
      hasSignal != oldDelegate.hasSignal ||
      selectedFinger != oldDelegate.selectedFinger;
}

class _ScreenVertex {
  const _ScreenVertex(this.point, this.depth, this.normal);
  final Offset point;
  final double depth;
  final _Point3 normal;
}

class _BonePose {
  const _BonePose(this.rotation, this.translation);
  const _BonePose.rest()
    : this(const _Rotation(0, 0, 0, 1), const _Point3.zero());
  final _Rotation rotation;
  final _Point3 translation;

  _Point3 apply(_Point3 point) => rotation.apply(point) + translation;

  _BonePose around(_Point3 pivot, _Rotation local) {
    final combined = rotation * local;
    return _BonePose(combined, apply(pivot) - combined.apply(pivot));
  }
}

class _Rotation {
  const _Rotation(this.x, this.y, this.z, this.w);
  factory _Rotation.about(_Point3 axis, double radians) {
    final sin = math.sin(radians * 0.5);
    return _Rotation(
      axis.x * sin,
      axis.y * sin,
      axis.z * sin,
      math.cos(radians * 0.5),
    );
  }
  final double x, y, z, w;

  _Rotation operator *(_Rotation rhs) => _Rotation(
    w * rhs.x + x * rhs.w + y * rhs.z - z * rhs.y,
    w * rhs.y - x * rhs.z + y * rhs.w + z * rhs.x,
    w * rhs.z + x * rhs.y - y * rhs.x + z * rhs.w,
    w * rhs.w - x * rhs.x - y * rhs.y - z * rhs.z,
  );

  _Point3 apply(_Point3 point) {
    if (w == 1) return point;
    final axis = _Point3(x, y, z);
    final twice = axis.cross(point) * 2;
    return point + twice * w + axis.cross(twice);
  }
}

class _Point3 {
  const _Point3(this.x, this.y, this.z);
  const _Point3.zero() : this(0, 0, 0);
  factory _Point3.fromList(List source) => _Point3(
    (source[0] as num).toDouble(),
    (source[1] as num).toDouble(),
    (source[2] as num).toDouble(),
  );
  final double x, y, z;

  _Point3 operator +(_Point3 other) =>
      _Point3(x + other.x, y + other.y, z + other.z);
  _Point3 operator -(_Point3 other) =>
      _Point3(x - other.x, y - other.y, z - other.z);
  _Point3 operator *(double scale) => _Point3(x * scale, y * scale, z * scale);
  double dot(_Point3 other) => x * other.x + y * other.y + z * other.z;
  _Point3 cross(_Point3 other) => _Point3(
    y * other.z - z * other.y,
    z * other.x - x * other.z,
    x * other.y - y * other.x,
  );
  double get length => math.sqrt(dot(this));
  _Point3 get unit => this * (1 / math.max(0.0001, length));
}
