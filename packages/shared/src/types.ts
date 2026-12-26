export type TraitGroup = 'chaos' | 'charm' | 'strategy' | 'temper';

/** Public card row. This type contains no secret fields. */
export interface Character {
  id: string;
  slug: string;
  name: string;
  title: string | null;
  trait_group: TraitGroup;
  chaos: number;
  charm: number;
  strategy: number;
  temper: number;
  crazy_part: string;
  catchphrase: string;
  catalog_version: number;
  active: boolean;
  created_at: string;
}

/** Row returned by public.viewer_characters. Never contains a secret. */
export type ViewerCharacterCard = Character;

/** Use only in server/admin or explicitly authorized housemate code. */
export interface CharacterSecret {
  character_id: string;
  secret: string;
  revealed_at: string | null;
  revealed_by: string | null;
}

/** Assignment data. Viewers must not query this table. */
export interface CharacterAssignment {
  season_id: string;
  character_id: string;
  user_id: string;
  assigned_at: string;
}

export interface PublishCharacterVersionArgs {
  p_slug: string;
  p_name: string;
  p_title: string | null;
  p_trait_group: TraitGroup;
  p_chaos: number;
  p_charm: number;
  p_strategy: number;
  p_temper: number;
  p_crazy_part: string;
  p_catchphrase: string;
  p_secret: string;
  p_active?: boolean;
}

export interface RevealCharacterSecretArgs {
  p_character_id: string;
}

export const GROUPS: Record<TraitGroup, string[]> = {
  chaos: ['bimpe-fire', 'chidera-omo-lagos', 'emeka-the-prophet', 'baba-ibeji'],
  charm: ['slim-tall-tayo', 'iyabo-untouchable', 'wale-showmance-king', 'hauwa-the-diva'],
  strategy: ['mimi-gold', 'pastor-tobi', 'aunty-nkechi', 'sade-the-banker'],
  temper: ['ngozi-dont-test-me', 'tunde-area-boy', 'coach-dayo'],
};
