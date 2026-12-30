import {getAddress, isAddress, type Address} from 'viem';
import {z} from 'zod';

// Lowercase addresses are accepted as is; mixed-case ones must carry a valid EIP-55 checksum.
// Parsed addresses are checksummed, as viem expects when encoding.
export const addressSchema = z
  .string()
  .refine((a) => isAddress(a, {strict: a !== a.toLowerCase()}), 'invalid address or checksum')
  .transform((a): Address => getAddress(a));

// Decimal string, since JSON numbers lose precision above 2^53.
export const uintSchema = z.string().regex(/^\d+$/).transform(BigInt);

export const networkSchema = z.object({
  chainName: z.string().min(1),
  isTestnet: z.boolean().default(false),
  // Empty until the receiver is deployed; the network registers no trigger meanwhile.
  receiver: addressSchema.or(z.literal('')),
  // Only for a receiver whose `onReport` accepts the forwarder alone: `createUpkeepWorkflow`
  // estimates the write as this address.
  forwarder: addressSchema.optional(),
});
export type NetworkConfig = z.infer<typeof networkSchema>;

/// Robots with more per-network fields pass `networkSchema.extend({...})`.
export function createConfigSchema<TNetwork extends z.ZodTypeAny = typeof networkSchema>(
  network: TNetwork = networkSchema as unknown as TNetwork,
) {
  return z.object({
    schedule: z.string(),
    evms: z.array(network),
  });
}

export const configSchema = createConfigSchema();
export type Config = z.infer<typeof configSchema>;
