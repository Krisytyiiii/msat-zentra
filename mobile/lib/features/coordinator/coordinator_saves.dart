// Zentra mobile — background coordinator writes.
//
// Booking / rescheduling a parent meeting and issuing / returning a device are
// handed to the app-wide save queue (the same Drive-style pill the adviser
// desks use) so the coordinator returns to the desk immediately and the write
// runs behind it. Every one of those writes is replay-safe: offline (or after
// a lost acknowledgement) it joins the outbox, the pill reports "waiting to
// sync", and the server still revalidates the request when it lands. Recording
// a meeting outcome stays synchronous and online-only.

import 'package:connectivity_plus/connectivity_plus.dart';

import '../../core/save_tasks.dart';
import '../../core/sync_outbox.dart';
import '../../shared/models.dart';
import '../../shared/user_messages.dart';
import 'coordinator_data.dart';
import 'coordinator_models.dart';

/// One meeting write: [meetingId] null books a new meeting, otherwise the
/// meeting is moved to [body]'s date/time/venue.
class CoordinatorMeetingSaveRequest {
  const CoordinatorMeetingSaveRequest({
    required this.detail,
    required this.body,
    this.meetingId,
  });

  final AdmCaseDetail detail;
  final AdmJson body;
  final String? meetingId;
}

/// Books or reschedules a parent meeting.
///
/// Replay-safe server-side: a repeat lands on the same slot and answers with
/// the existing row, so a queued write drained by the outbox can never create
/// a duplicate meeting or re-notify the desk.
Future<SaveTaskResult> runCoordinatorMeetingSave({
  required CoordinatorRepository repository,
  required CoordinatorMeetingSaveRequest request,
  required Outbox outbox,
  Future<void> Function(String id, int count)? onQueued,
}) async {
  final meetingId = request.meetingId;
  final booking = meetingId == null;
  final path = booking
      ? CoordinatorRepository.meetingBookPath(request.detail)
      : CoordinatorRepository.meetingReschedulePath(meetingId);
  final connectivity = await Connectivity().checkConnectivity();
  final offline = connectivity.contains(ConnectivityResult.none);
  if (!offline) {
    try {
      if (booking) {
        await repository.book(request.detail, request.body);
        return const SaveTaskResult(
          saved: 1,
          message: 'Parent meeting booked',
        );
      }
      await repository.reschedule(meetingId, request.body);
      return const SaveTaskResult(
        saved: 1,
        message: 'Meeting rescheduled',
      );
    } on ApiException catch (error) {
      // A real answer (locked case, open meeting, cancelled referral) belongs
      // on the pill. Only a transport failure falls through: the request may
      // have been accepted with its response lost.
      if (!isOfflineError(error)) rethrow;
    }
  }
  final operationId = await outbox.enqueue(
    method: booking ? 'POST' : 'PATCH',
    path: path,
    body: request.body,
  );
  await onQueued?.call(operationId, 1);
  return SaveTaskResult(
    queued: 1,
    message: booking
        ? 'Parent meeting queued — waiting to sync'
        : 'Meeting reschedule queued — waiting to sync',
  );
}

/// Issues a device to a principal-approved learner.
///
/// Online, `issueDevice` rechecks the approvals list against the server before
/// writing so a stale picker can never issue to an ineligible case. Offline
/// (or after a lost acknowledgement) the write joins the outbox and stays
/// visibly queued; the endpoint is idempotent per learner + serial and
/// re-checks the same eligibility rule server-side on replay.
Future<SaveTaskResult> runCoordinatorIssueDevice({
  required CoordinatorRepository repository,
  required AdmCaseRow learner,
  required String type,
  required String serial,
  required String notes,
  required Outbox outbox,
  Future<void> Function(String id, int count)? onQueued,
}) async {
  final body = CoordinatorRepository.deviceIssueBody(
    learner,
    type,
    serial,
    notes,
  );
  final connectivity = await Connectivity().checkConnectivity();
  final offline = connectivity.contains(ConnectivityResult.none);
  if (!offline) {
    try {
      await repository.issueDevice(learner, type, serial, notes);
      return const SaveTaskResult(saved: 1, message: 'Device issued');
    } on ApiException catch (error) {
      // A real server answer (serial clash, ineligible learner) belongs on the
      // pill. Only a transport failure falls through: the request may have
      // been accepted with its response lost.
      if (!isOfflineError(error)) rethrow;
    }
  }
  final operationId = await outbox.enqueue(
    method: 'POST',
    path: CoordinatorRepository.deviceIssuePath,
    body: body,
  );
  await onQueued?.call(operationId, 1);
  return const SaveTaskResult(
    queued: 1,
    message: 'Device issue queued — waiting to sync',
  );
}

/// Records a device return against the school ledger.
///
/// A device that is already returned is the desired end state, not a failure:
/// the desk's cards can be a few seconds stale after another coordinator or an
/// earlier tap, and the server answers `ALREADY_RETURNED` (409) for it. Treat
/// that as a completed save so the pill never reports a queue error for a
/// return that is already on record. Offline returns queue through the outbox
/// (the same end state, so the replay accepts the same code).
Future<SaveTaskResult> runCoordinatorReturnDevice({
  required CoordinatorRepository repository,
  required String deviceId,
  required Outbox outbox,
  Future<void> Function(String id, int count)? onQueued,
}) async {
  final path = CoordinatorRepository.deviceReturnPath(deviceId);
  final connectivity = await Connectivity().checkConnectivity();
  final offline = connectivity.contains(ConnectivityResult.none);
  if (!offline) {
    try {
      await repository.returnDevice(deviceId);
      return const SaveTaskResult(saved: 1, message: 'Device return recorded');
    } on ApiException catch (error) {
      if (error.code == 'ALREADY_RETURNED') {
        return const SaveTaskResult(
          saved: 1,
          message: 'Device was already returned',
        );
      }
      if (!isOfflineError(error)) rethrow;
    }
  }
  final operationId = await outbox.enqueue(
    method: 'POST',
    path: path,
    body: const <String, dynamic>{},
    // A lost acknowledgement replays into an already-returned device; that is
    // the desired end state, not a failed sync that would block the FIFO.
    meta: const {
      'acceptCodes': ['ALREADY_RETURNED'],
    },
  );
  await onQueued?.call(operationId, 1);
  return const SaveTaskResult(
    queued: 1,
    message: 'Device return queued — waiting to sync',
  );
}
