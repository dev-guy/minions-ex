import { useEffect, useState } from "react";
import { formatDistanceStrict } from "date-fns";
import { formatDateTime } from "./dates";

export function ElapsedTime({ since }: { since: number }) {
  const [now, setNow] = useState(() => Date.now());

  useEffect(() => {
    setNow(Date.now());
    const interval = window.setInterval(() => setNow(Date.now()), 1000);
    return () => window.clearInterval(interval);
  }, [since]);

  const elapsed = formatDistanceStrict(Math.min(since, now), now, {
    addSuffix: true,
    roundingMethod: "floor",
  });

  return (
    <span role="timer" aria-live="off" title={formatDateTime(since)}>
      {elapsed}
    </span>
  );
}
