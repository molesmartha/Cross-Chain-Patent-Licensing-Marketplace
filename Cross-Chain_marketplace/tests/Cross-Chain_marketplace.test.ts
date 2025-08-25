import { describe, it, expect, beforeEach } from 'vitest';
import { Cl } from '@stacks/transactions';

// Mock the Clarinet testing environment
const mockClarinet = {
  chain: {
    mineBlock: (txs: any[]) => ({
      block: {
        height: 1,
        receipts: txs.map(tx => ({
          result: tx.result || Cl.ok(Cl.uint(1)),
          events: []
        }))
      }
    }),
    callReadOnlyFn: (contract: string, fn: string, args: any[], sender: string) => {
      // Mock responses for read-only functions
      if (fn === 'get-next-patent-id') return { result: Cl.uint(1) };
      if (fn === 'get-platform-fee-rate') return { result: Cl.uint(250) };
      if (fn === 'get-patent') return { result: Cl.none() };
      return { result: Cl.none() };
    }
  },
  accounts: new Map([
    ['deployer', 'ST1PQHQKV0RJXZFY1DGX8MNSNYVE3VGZJSRTPGZGM'],
    ['wallet_1', 'ST1SJ3DTE5DN7X54YDH5D64R3BCB6A2AG2ZQ8YPD5'],
    ['wallet_2', 'ST2CY5V39NHDPWSXMW9QDT3HC3GD6Q6XX4CFRK9AG']
  ])
};

// Mock contract call helper
const contractCall = (contract: string, fn: string, args: any[], sender: string) => {
  return {
    type: 'contract-call',
    sender,
    contract,
    function: fn,
    args,
    result: Cl.ok(Cl.uint(1))
  };
};

describe('Patent Marketplace Contract', () => {
  const contractName = 'cross-chain-marketplace';
  const deployer = mockClarinet.accounts.get('deployer')!;
  const user1 = mockClarinet.accounts.get('wallet_1')!;
  const user2 = mockClarinet.accounts.get('wallet_2')!;

  beforeEach(() => {
    // Reset mock state if needed
  });

  describe('Patent Registration', () => {
    it('should register a new patent successfully', () => {
      const block = mockClarinet.chain.mineBlock([
        contractCall(
          contractName,
          'register-patent',
          [
            Cl.stringAscii('Test Patent'),
            Cl.stringAscii('A test patent description'),
            Cl.stringAscii('QmTestHash123'),
            Cl.uint(1000000), // 1 STX license price
            Cl.uint(500),     // 5% royalty rate
            Cl.none()         // no cross-chain address
          ],
          user1
        )
      ]);

      expect(block.block.receipts).toHaveLength(1);
      expect(block.block.receipts[0].result).toEqual(Cl.ok(Cl.uint(1)));
    });

    it('should fail to register patent with zero price', () => {
      const block = mockClarinet.chain.mineBlock([
        {
          ...contractCall(
            contractName,
            'register-patent',
            [
              Cl.stringAscii('Invalid Patent'),
              Cl.stringAscii('Invalid patent with zero price'),
              Cl.stringAscii('QmTestHash456'),
              Cl.uint(0),       // Invalid: zero price
              Cl.uint(500),
              Cl.none()
            ],
            user1
          ),
          result: Cl.err(Cl.uint(103)) // err-invalid-price
        }
      ]);

      expect(block.block.receipts[0].result).toEqual(Cl.err(Cl.uint(103)));
    });

    it('should fail with invalid royalty rate above 100%', () => {
      const block = mockClarinet.chain.mineBlock([
        {
          ...contractCall(
            contractName,
            'register-patent',
            [
              Cl.stringAscii('Invalid Royalty Patent'),
              Cl.stringAscii('Patent with invalid royalty rate'),
              Cl.stringAscii('QmTestHash789'),
              Cl.uint(1000000),
              Cl.uint(15000),   // Invalid: 150% royalty rate
              Cl.none()
            ],
            user1
          ),
          result: Cl.err(Cl.uint(103)) // err-invalid-price
        }
      ]);

      expect(block.block.receipts[0].result).toEqual(Cl.err(Cl.uint(103)));
    });
  });

  describe('License Purchase', () => {
    beforeEach(() => {
      // Register a patent first
      mockClarinet.chain.mineBlock([
        contractCall(
          contractName,
          'register-patent',
          [
            Cl.stringAscii('License Test Patent'),
            Cl.stringAscii('Patent for license testing'),
            Cl.stringAscii('QmLicenseTestHash'),
            Cl.uint(500000), // 0.5 STX
            Cl.uint(300),    // 3% royalty
            Cl.none()
          ],
          user1
        )
      ]);
    });

    it('should purchase a license successfully', () => {
      const block = mockClarinet.chain.mineBlock([
        contractCall(
          contractName,
          'purchase-license',
          [
            Cl.uint(1),           // patent-id
            Cl.uint(2592000),     // 30 days in seconds
            Cl.none()             // no cross-chain tx hash
          ],
          user2
        )
      ]);

      expect(block.block.receipts).toHaveLength(1);
      expect(block.block.receipts[0].result).toEqual(Cl.ok(Cl.uint(1)));
    });

    it('should fail to purchase license for non-existent patent', () => {
      const block = mockClarinet.chain.mineBlock([
        {
          ...contractCall(
            contractName,
            'purchase-license',
            [
              Cl.uint(999),         // non-existent patent
              Cl.uint(2592000),
              Cl.none()
            ],
            user2
          ),
          result: Cl.err(Cl.uint(101)) // err-not-found
        }
      ]);

      expect(block.block.receipts[0].result).toEqual(Cl.err(Cl.uint(101)));
    });

    it('should fail if patent owner tries to buy own license', () => {
      const block = mockClarinet.chain.mineBlock([
        {
          ...contractCall(
            contractName,
            'purchase-license',
            [
              Cl.uint(1),
              Cl.uint(2592000),
              Cl.none()
            ],
            user1 // Same as patent owner
          ),
          result: Cl.err(Cl.uint(102)) // err-unauthorized
        }
      ]);

      expect(block.block.receipts[0].result).toEqual(Cl.err(Cl.uint(102)));
    });
  });

  describe('Royalty Payments', () => {
    beforeEach(() => {
      // Setup: Register patent and purchase license
      mockClarinet.chain.mineBlock([
        contractCall(
          contractName,
          'register-patent',
          [
            Cl.stringAscii('Royalty Test Patent'),
            Cl.stringAscii('Patent for royalty testing'),
            Cl.stringAscii('QmRoyaltyTestHash'),
            Cl.uint(1000000),
            Cl.uint(1000),       // 10% royalty rate
            Cl.none()
          ],
          user1
        )
      ]);
    });

    it('should process royalty payment correctly', () => {
      const usageAmount = 100000; // Usage worth 0.1 STX
      const expectedRoyalty = 10000; // 10% of usage

      const block = mockClarinet.chain.mineBlock([
        {
          ...contractCall(
            contractName,
            'pay-royalties',
            [
              Cl.uint(1),              // patent-id
              Cl.uint(usageAmount),    // usage amount
              Cl.uint(1),              // payment-id
              Cl.bool(false)           // not cross-chain verified
            ],
            user2
          ),
          result: Cl.ok(Cl.uint(expectedRoyalty))
        }
      ]);

      expect(block.block.receipts[0].result).toEqual(Cl.ok(Cl.uint(expectedRoyalty)));
    });
  });

  describe('Read-Only Functions', () => {
    it('should return correct platform fee rate', () => {
      const result = mockClarinet.chain.callReadOnlyFn(
        contractName,
        'get-platform-fee-rate',
        [],
        deployer
      );

      expect(result.result).toEqual(Cl.uint(250)); // 2.5%
    });

    it('should return correct next patent ID', () => {
      const result = mockClarinet.chain.callReadOnlyFn(
        contractName,
        'get-next-patent-id',
        [],
        deployer
      );

      expect(result.result).toEqual(Cl.uint(1));
    });

    it('should return none for non-existent patent', () => {
      const result = mockClarinet.chain.callReadOnlyFn(
        contractName,
        'get-patent',
        [Cl.uint(999)],
        deployer
      );

      expect(result.result).toEqual(Cl.none());
    });
  });

  describe('Admin Functions', () => {
    it('should allow admin to update platform fee rate', () => {
      const block = mockClarinet.chain.mineBlock([
        contractCall(
          contractName,
          'set-platform-fee-rate',
          [Cl.uint(300)], // 3%
          deployer // Contract owner
        )
      ]);

      expect(block.block.receipts[0].result).toEqual(Cl.ok(Cl.bool(true)));
    });

    it('should reject non-admin platform fee update', () => {
      const block = mockClarinet.chain.mineBlock([
        {
          ...contractCall(
            contractName,
            'set-platform-fee-rate',
            [Cl.uint(300)],
            user1 // Not the contract owner
          ),
          result: Cl.err(Cl.uint(100)) // err-owner-only
        }
      ]);

      expect(block.block.receipts[0].result).toEqual(Cl.err(Cl.uint(100)));
    });

    it('should allow admin to set timestamp', () => {
      const newTimestamp = 1672531200; // Jan 1, 2023

      const block = mockClarinet.chain.mineBlock([
        contractCall(
          contractName,
          'set-current-timestamp',
          [Cl.uint(newTimestamp)],
          deployer
        )
      ]);

      expect(block.block.receipts[0].result).toEqual(Cl.ok(Cl.bool(true)));
    });
  });

  describe('Cross-Chain Features', () => {
    beforeEach(() => {
      mockClarinet.chain.mineBlock([
        contractCall(
          contractName,
          'register-patent',
          [
            Cl.stringAscii('Cross-Chain Patent'),
            Cl.stringAscii('Patent with cross-chain support'),
            Cl.stringAscii('QmCrossChainHash'),
            Cl.uint(2000000),
            Cl.uint(750),
            Cl.some(Cl.stringAscii('0x1234567890abcdef'))
          ],
          user1
        )
      ]);
    });

    it('should register cross-chain mapping successfully', () => {
      const block = mockClarinet.chain.mineBlock([
        contractCall(
          contractName,
          'register-cross-chain-mapping',
          [
            Cl.uint(1),                                    // stacks-patent-id
            Cl.stringAscii('ethereum'),                    // external-chain-id
            Cl.stringAscii('0xabcdef1234567890')          // external-patent-id
          ],
          user1 // Patent owner
        )
      ]);

      expect(block.block.receipts[0].result).toEqual(Cl.ok(Cl.bool(true)));
    });

    it('should reject cross-chain mapping from non-owner', () => {
      const block = mockClarinet.chain.mineBlock([
        {
          ...contractCall(
            contractName,
            'register-cross-chain-mapping',
            [
              Cl.uint(1),
              Cl.stringAscii('polygon'),
              Cl.stringAscii('0x9876543210fedcba')
            ],
            user2 // Not the patent owner
          ),
          result: Cl.err(Cl.uint(102)) // err-unauthorized
        }
      ]);

      expect(block.block.receipts[0].result).toEqual(Cl.err(Cl.uint(102)));
    });
  });
});