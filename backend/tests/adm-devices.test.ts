import { beforeEach, describe, expect, it, vi } from "vitest";

const mocks = vi.hoisted(() => ({
  deviceFindFirst: vi.fn(),
  deviceCreate: vi.fn(),
  profileFindUnique: vi.fn(),
  userFindUnique: vi.fn(),
}));

vi.mock("../src/lib/prisma.js", () => ({
  prisma: {
    admDevice: {
      findFirst: mocks.deviceFindFirst,
      create: mocks.deviceCreate,
    },
    admLearnerProfile: { findUnique: mocks.profileFindUnique },
    user: { findUnique: mocks.userFindUnique },
  },
}));
vi.mock("../src/lib/audit.js", () => ({ writeAudit: vi.fn() }));
vi.mock("../src/lib/notify.js", () => ({
  fanoutNotification: vi.fn(),
  fanoutToRole: vi.fn(),
  notifyLearnerAudience: vi.fn(),
}));

import { issueDevice } from "../src/services/adm/devices.service.js";

const ctx = {
  userId: "coordinator-1",
  role: "adm_coordinator" as const,
  termId: "term-1",
};

const input = {
  admLearnerProfileId: "profile-1",
  deviceType: "Tablet",
  deviceSerial: "SN-1",
  conditionNotes: "Good",
};

const profile = {
  id: "profile-1",
  approvedBy: "principal-1",
  studentId: "student-1",
  student: { user: { fullName: "Mira Learner" } },
  referral: { id: "referral-1", referredBy: "adviser-1" },
  devices: [],
};

const activeDevice = {
  id: "device-1",
  admLearnerProfileId: "profile-1",
  deviceType: "Tablet",
  deviceSerial: "SN-1",
  issuedBy: "coordinator-1",
  issuedDate: new Date("2026-12-01T00:00:00Z"),
  returnedDate: null,
  conditionNotes: "Good",
};

beforeEach(() => {
  vi.resetAllMocks();
  mocks.deviceFindFirst.mockResolvedValue(null);
  mocks.profileFindUnique.mockResolvedValue(profile);
  mocks.userFindUnique.mockResolvedValue({ fullName: "Coordinator Name" });
  mocks.deviceCreate.mockResolvedValue(activeDevice);
});

describe("issueDevice (queued offline replay safety)", () => {
  it("replays a lost acknowledgement into the device the first attempt created", async () => {
    mocks.deviceFindFirst.mockResolvedValue(activeDevice);

    const device = await issueDevice(ctx, input);

    expect(device).toEqual(activeDevice);
    expect(mocks.deviceCreate).not.toHaveBeenCalled();
    expect(mocks.profileFindUnique).not.toHaveBeenCalled();
  });

  it("still rejects a serial issued to a different learner", async () => {
    mocks.deviceFindFirst.mockResolvedValue({
      ...activeDevice,
      admLearnerProfileId: "profile-2",
    });

    await expect(issueDevice(ctx, input)).rejects.toMatchObject({
      status: 409,
      code: "DEVICE_SERIAL_IN_USE",
    });
    expect(mocks.deviceCreate).not.toHaveBeenCalled();
  });

  it("refuses a learner the Principal has not approved", async () => {
    mocks.profileFindUnique.mockResolvedValue({ ...profile, approvedBy: null });

    await expect(issueDevice(ctx, input)).rejects.toMatchObject({
      status: 409,
      code: "DEVICE_NOT_ELIGIBLE",
    });
    expect(mocks.deviceCreate).not.toHaveBeenCalled();
  });

  it("refuses a learner who already holds a device", async () => {
    // The picker excludes anyone with a device row (issued or returned); a
    // queued issue skips the client's recheck, so the server must enforce it.
    mocks.profileFindUnique.mockResolvedValue({
      ...profile,
      devices: [{ id: "device-0" }],
    });

    await expect(issueDevice(ctx, input)).rejects.toMatchObject({
      status: 409,
      code: "DEVICE_NOT_ELIGIBLE",
    });
    expect(mocks.deviceCreate).not.toHaveBeenCalled();
  });

  it("still issues to an eligible approved learner", async () => {
    const device = await issueDevice(ctx, input);

    expect(device).toEqual(activeDevice);
    expect(mocks.deviceCreate).toHaveBeenCalledWith({
      data: {
        admLearnerProfileId: "profile-1",
        deviceType: "Tablet",
        deviceSerial: "SN-1",
        conditionNotes: "Good",
        issuedBy: "coordinator-1",
        issuedDate: expect.any(Date),
      },
    });
  });
});
