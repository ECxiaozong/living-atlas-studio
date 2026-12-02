/** TypeScript representation of the board JSON and the macOS widget contract.
 * These types are consumed by the ES modules at check time only. */
export interface Tag {
  name: string;
  color: string;
}

export interface Point {
  x: number;
  y: number;
}

export interface CameraPose extends Point {
  zoom: number;
}

export interface ReviewTarget {
  id: string;
  parent_region_id?: string | null;
  tags?: Tag[];
}

export interface ReviewMark {
  id: string;
  target_id: string;
  target_title: string;
  region_title?: string | null;
  kind: 'question' | 'risk' | 'todo' | 'approved';
  note: string;
  resolution?: string | null;
  resolved: boolean;
  created_at: string;
  resolved_at?: string;
  anchor?: Record<string, string>;
}

export interface SketchAnnotation extends Point {
  id: string;
  text: string;
  ink: string;
  width: number;
  height: number;
  target_card_id: string | null;
  target_card_title: string | null;
  region_id: string | null;
  region_title: string | null;
  relation: 'overlap' | 'nearby' | 'free';
}

export type WidgetMessage =
  | { type: 'ready' }
  | { type: 'save'; content?: string | object; thumbnailDataUrl?: string; thumbnailsByKey?: Record<string, string>;
      thumbnailsByRoom?: Record<string, string>; params?: Record<string, string> }
  | { type: 'resolveMark'; markId: string; resolution?: string }
  | { type: 'createMark'; kind: ReviewMark['kind']; text: string; anchor: Record<string, string | number> }
  | { type: 'focusTarget'; match: Record<string, string> }
  | { type: 'roomChanged'; room: string }
  | { type: 'notify'; message: string };
