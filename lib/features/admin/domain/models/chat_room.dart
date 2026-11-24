class ChatRoom {
  const ChatRoom({
    required this.id,
    required this.name,
    required this.type,
    this.category = 'academic',
    this.subjectId,
    this.subjectName,
    this.collegeId,
    this.branch,
    this.semester,
    this.batch,
    this.isArchived = false,
    this.isLocked = false,
    this.lockedBy,
    this.lockReason,
    this.lockedAt,
    this.createdBy,
    this.createdAt,
  });

  final String id;
  final String name;
  final String type; // 'subject', 'batch', 'club', 'broadcast', 'public'
  final String category; // 'academic', 'project_study', 'interest_skill', 'official_announcements'
  final String? subjectId;
  final String? subjectName;
  final String? collegeId;
  final String? branch;
  final int? semester;
  final String? batch;
  final bool isArchived;
  final bool isLocked;
  final String? lockedBy;
  final String? lockReason;
  final DateTime? lockedAt;
  final String? createdBy;
  final DateTime? createdAt;

  factory ChatRoom.fromJson(Map<String, dynamic> json) {
    return ChatRoom(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      type: json['type']?.toString() ?? 'subject',
      category: json['category']?.toString() ?? 'academic',
      subjectId: json['subject_id']?.toString(),
      subjectName: json['subject_name']?.toString(),
      collegeId: json['college_id']?.toString(),
      branch: json['branch']?.toString(),
      semester: (json['semester'] as num?)?.toInt(),
      batch: json['batch']?.toString(),
      isArchived: json['is_archived'] == true,
      isLocked: json['is_locked'] == true,
      lockedBy: json['locked_by']?.toString(),
      lockReason: json['lock_reason']?.toString(),
      lockedAt: json['locked_at'] != null ? DateTime.tryParse(json['locked_at'].toString()) : null,
      createdBy: json['created_by']?.toString(),
      createdAt: json['created_at'] != null
          ? DateTime.tryParse(json['created_at'].toString())
          : null,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      if (id.isNotEmpty) 'id': id,
      'name': name,
      'type': type,
      'category': category.isNotEmpty ? category : (type == 'subject' ? 'academic' : (type == 'batch' ? 'academic' : 'interest_skill')),
      'joining_policy': 'public_academic',
      if (subjectId != null && subjectId!.trim().isNotEmpty) 'subject_id': subjectId,
      if (collegeId != null && collegeId!.trim().isNotEmpty) 'college_id': collegeId,
      if (branch != null && branch!.trim().isNotEmpty) 'branch': branch,
      if (semester != null) 'semester': semester,
      if (batch != null && batch!.trim().isNotEmpty) 'batch': batch,
      'is_archived': isArchived,
      'is_locked': isLocked,
      if (lockReason != null) 'lock_reason': lockReason,
      if (createdBy != null && createdBy!.trim().isNotEmpty) 'created_by': createdBy,
    };
  }

  ChatRoom copyWith({
    String? id,
    String? name,
    String? type,
    String? category,
    String? subjectId,
    String? subjectName,
    String? collegeId,
    String? branch,
    int? semester,
    String? batch,
    bool? isArchived,
    bool? isLocked,
    String? lockedBy,
    String? lockReason,
    DateTime? lockedAt,
    String? createdBy,
  }) {
    return ChatRoom(
      id: id ?? this.id,
      name: name ?? this.name,
      type: type ?? this.type,
      category: category ?? this.category,
      subjectId: subjectId ?? this.subjectId,
      subjectName: subjectName ?? this.subjectName,
      collegeId: collegeId ?? this.collegeId,
      branch: branch ?? this.branch,
      semester: semester ?? this.semester,
      batch: batch ?? this.batch,
      isArchived: isArchived ?? this.isArchived,
      isLocked: isLocked ?? this.isLocked,
      lockedBy: lockedBy ?? this.lockedBy,
      lockReason: lockReason ?? this.lockReason,
      lockedAt: lockedAt ?? this.lockedAt,
      createdBy: createdBy ?? this.createdBy,
      createdAt: createdAt,
    );
  }
}
