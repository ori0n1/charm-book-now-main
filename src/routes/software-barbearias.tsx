import { createFileRoute } from "@tanstack/react-router";
import { SegmentGrowthPage, segmentHead } from "@/components/landing/segment-growth";
import { getSegmentGrowth } from "@/lib/segment-growth";

const segment = getSegmentGrowth("/software-barbearias");
export const Route = createFileRoute("/software-barbearias")({
  head: () => segmentHead(segment),
  component: () => <SegmentGrowthPage segment={segment} />,
});
