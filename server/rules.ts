import { z } from 'zod';

/** Reduces any way of writing an Indian mobile number to its 10 digits, or null if invalid. */
export function normalisePhone(input: string): string | null {
  let d = input.replace(/\D/g, '');
  if (d.length === 12 && d.startsWith('91')) d = d.slice(2);
  else if (d.length === 11 && d.startsWith('0')) d = d.slice(1);
  return /^[6-9]\d{9}$/.test(d) ? d : null;
}

export function distanceMetres(lat1: number, lng1: number, lat2: number, lng2: number): number {
  const rad = Math.PI / 180;
  const a =
    Math.sin(((lat2 - lat1) * rad) / 2) ** 2 +
    Math.cos(lat1 * rad) * Math.cos(lat2 * rad) * Math.sin(((lng2 - lng1) * rad) / 2) ** 2;
  return 2 * 6371000 * Math.asin(Math.min(1, Math.sqrt(a)));
}

const HOUR = 3600_000;
export const CHECKIN_OPENS_BEFORE = 2 * HOUR;
export const CHECKIN_CLOSES_AFTER = 1 * HOUR;
/** Nobody can check in from further away than this, whatever the event's own limit. */
export const MAX_DISTANCE = 200;

export const phone = z.string().transform((v, ctx) => {
  const p = normalisePhone(v);
  if (!p) {
    ctx.addIssue({ code: 'custom', message: 'Enter a valid 10-digit mobile number' });
    return z.NEVER;
  }
  return p;
});
export const pin = z.string().regex(/^\d{6}$/, 'PIN must be 6 digits');
export const name = z.string().trim().min(2, 'Enter a name').max(80, 'Name is too long');
export const tag = z.string().trim().max(40, 'Tag is too long').transform((v) => v || null).nullable();
export const guests = z.object({
  guests: z.number().int().min(0).max(50, 'At most 50 people can come with a member'),
  guestNames: z.array(z.string().trim().max(80)).max(50).default([]).transform((a) => a.filter(Boolean)),
  familyIds: z.array(z.uuid()).max(50).default([]).transform((a) => [...new Set(a)]),
}).refine((g) => g.guestNames.length + g.familyIds.length <= g.guests, 'There are more names than people');

const MAX_PHOTO = 400_000;
export const photo = z.string().max(MAX_PHOTO * 1.4, 'Photo is too large').transform((v, ctx) => {
  const data = Buffer.from(v, 'base64');
  const type = data.subarray(0, 3).equals(Buffer.from([0xff, 0xd8, 0xff])) ? 'image/jpeg'
    : data.subarray(0, 8).equals(Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])) ? 'image/png'
    : data.subarray(0, 4).toString('latin1') === 'RIFF' && data.subarray(8, 12).toString('latin1') === 'WEBP' ? 'image/webp'
    : null;
  if (!type || data.length > MAX_PHOTO) {
    ctx.addIssue({ code: 'custom', message: 'Choose a smaller JPG or PNG photo' });
    return z.NEVER;
  }
  return { data, type };
});
