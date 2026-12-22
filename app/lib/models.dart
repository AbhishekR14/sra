typedef Json = Map<String, dynamic>;

DateTime _time(dynamic v) => DateTime.parse(v as String).toLocal();

/// The people who came, or will come, along with a member.
class Party {
  const Party([this.guests = 0, this.names = const []]);
  factory Party.fromJson(Json j) => Party(j['guests'] as int, List<String>.from(j['guest_names'] as List));
  final int guests;
  final List<String> names;

  Json toRequest() => {'guests': guests, 'guestNames': names};
  Json toJson() => {'guests': guests, 'guest_names': names};

  /// For example "+3 (Meena, Arjun)".
  String get label => guests == 0 ? 'Came alone' : '+$guests${names.isEmpty ? '' : ' (${names.join(', ')})'}';
}

String roleLabel(String role) => switch (role) { 'main_admin' => 'Main admin', 'admin' => 'Admin', _ => 'Member' };

class Member {
  Member.fromJson(Json j)
      : id = j['id'],
        name = j['name'],
        phone = j['phone'],
        photoVersion = j['photo_version'],
        tag = j['tag'],
        requestedTag = j['requested_tag'],
        role = j['role'],
        status = j['status'] ?? 'active',
        joinedOn = j['joined_on'],
        hasLogin = j['has_login'] ?? true,
        mustChangePin = j['must_change_pin'] ?? false;

  final String id, name, role, status;

  /// Empty for long-time members, for whom every event counts.
  final String? joinedOn;
  final String? phone, tag, requestedTag;
  final int photoVersion;
  final bool hasLogin, mustChangePin;

  bool get isAdmin => role != 'member';
  bool get isMainAdmin => role == 'main_admin';
  bool get isActive => status == 'active';
}

class Registration {
  Registration.fromJson(Json j)
      : id = j['id'],
        name = j['name'],
        phone = j['phone'],
        hasPhoto = j['has_photo'],
        tag = j['requested_tag'],
        matches = j['matches'],
        matchHasLeft = j['matches_status'] == 'left',
        createdAt = _time(j['created_at']);

  final String id, name, phone;
  final bool hasPhoto, matchHasLeft;
  final String? tag, matches;
  final DateTime createdAt;
}

class Event {
  Event.fromJson(Json j)
      : id = j['id'],
        name = j['name'],
        description = j['description'],
        venue = j['venue'],
        startsAt = _time(j['starts_at']),
        endsAt = _time(j['ends_at']),
        lat = (j['lat'] as num?)?.toDouble(),
        lng = (j['lng'] as num?)?.toDouble(),
        radius = j['radius_m'],
        remind = j['remind'],
        cancelled = j['cancelled'],
        checkinCode = j['checkin_code'],
        attended = j['my_attendance'] == null ? null : Party.fromJson(j['my_attendance']),
        rsvp = j['my_rsvp'] == null ? null : Party.fromJson(j['my_rsvp']),
        coming = j['my_rsvp']?['coming'],
        presentMembers = j['present_members'] ?? 0,
        presentGuests = j['present_guests'] ?? 0,
        comingMembers = j['coming_members'] ?? 0,
        comingGuests = j['coming_guests'] ?? 0;

  final String id, name, description, venue;
  final DateTime startsAt, endsAt;
  final double? lat, lng;
  final int radius, presentMembers, presentGuests, comingMembers, comingGuests;
  final bool remind, cancelled;
  final String? checkinCode;
  final Party? attended, rsvp;

  /// Null until the member has answered.
  final bool? coming;

  bool get isOver => endsAt.isBefore(DateTime.now());
  bool get checkinOpen {
    final now = DateTime.now();
    return !cancelled &&
        now.isAfter(startsAt.subtract(const Duration(hours: 2))) &&
        now.isBefore(endsAt.add(const Duration(hours: 1)));
  }
}

class Notice {
  Notice.fromJson(Json j)
      : id = j['id'],
        title = j['title'],
        body = j['body'],
        eventId = j['event_id'],
        createdAt = _time(j['created_at']);
  final String id, title, body;
  final String? eventId;
  final DateTime createdAt;
}

class EventFeedback {
  EventFeedback.fromJson(Json j)
      : memberId = j['member_id'],
        name = j['name'],
        phone = j['phone'],
        photoVersion = j['photo_version'],
        isComplaint = j['kind'] == 'complaint',
        message = j['message'],
        createdAt = _time(j['created_at']);
  final String memberId, name, message;
  final String? phone;
  final int photoVersion;
  final bool isComplaint;
  final DateTime createdAt;
}

/// Finds members whose name or phone number starts with what was typed so far.
/// Any word of the name counts, so "ku" finds "Ravi Kumar".
List<Member> searchMembers(Iterable<Member> members, String query) {
  final words = query.toLowerCase().split(RegExp(r'[\s.]+')).where((w) => w.isNotEmpty).toList();
  if (words.isEmpty) return members.toList();
  if (RegExp(r'^[\d\s+\-]+$').hasMatch(query)) {
    var digits = query.replaceAll(RegExp(r'\D'), '');
    if (query.trim().startsWith('+91')) digits = digits.substring(2);
    final starts = members.where((m) => m.phone?.startsWith(digits) ?? false).toList();
    if (digits.length < 4) return starts;
    // People often remember only the last few digits.
    return [...starts, ...members.where((m) => (m.phone?.endsWith(digits) ?? false) && !starts.contains(m))];
  }
  bool matches(Member m) {
    final names = m.name.toLowerCase().split(RegExp(r'[\s.]+'));
    return words.every((w) => names.any((n) => n.startsWith(w)) || (m.phone?.startsWith(w) ?? false));
  }

  final found = members.where(matches).toList();
  bool first(Member m) => m.name.toLowerCase().startsWith(words.first);
  return [...found.where(first), ...found.where((m) => !first(m))];
}

/// Splits a check-in link into its event and code, or null if it is some other QR code.
({String eventId, String code})? parseCheckin(String text) {
  final m = RegExp(r'checkin/([0-9a-fA-F-]{36})/([\w-]+)$').firstMatch(text.trim());
  return m == null ? null : (eventId: m[1]!, code: m[2]!);
}

/// True if [latest] is a higher version than [current], such as 1.2.0 over 1.1.9.
bool isNewer(String? latest, String current) {
  List<int> parts(String v) => v.split('+').first.split('.').map((p) => int.tryParse(p) ?? 0).toList();
  if (latest == null) return false;
  final a = parts(latest), b = parts(current);
  for (var i = 0; i < 3; i++) {
    final x = i < a.length ? a[i] : 0, y = i < b.length ? b[i] : 0;
    if (x != y) return x > y;
  }
  return false;
}
