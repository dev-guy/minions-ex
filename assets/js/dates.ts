// Dates and times as people read them: in the browser's language and time
// zone, without naming the zone. Machine formats (date inputs, file names)
// don't go through here.
type DateValue = string | number | Date;

const dateTimeFormat = new Intl.DateTimeFormat(undefined, {
  dateStyle: "medium",
  timeStyle: "short",
});
const dateFormat = new Intl.DateTimeFormat(undefined, { dateStyle: "medium" });
const timeFormat = new Intl.DateTimeFormat(undefined, { timeStyle: "short" });
const weekdayTimeFormat = new Intl.DateTimeFormat(undefined, {
  weekday: "short",
  month: "short",
  day: "numeric",
  hour: "numeric",
  minute: "2-digit",
});

// For example "Dec 8, 2026, 9:20 AM" in US English.
export const formatDateTime = (value: DateValue) =>
  dateTimeFormat.format(new Date(value));

// For example "Dec 8, 2026".
export const formatDate = (value: DateValue) =>
  dateFormat.format(new Date(value));

// For example "9:20 AM".
export const formatTime = (value: DateValue) =>
  timeFormat.format(new Date(value));

// For example "Tue, Dec 8, 9:20 AM": a time in the coming days.
export const formatWeekdayTime = (value: DateValue) =>
  weekdayTimeFormat.format(new Date(value));
