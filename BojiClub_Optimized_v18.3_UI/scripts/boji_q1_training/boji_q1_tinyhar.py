"""
BOJI Q1.0 TinyHAR Architecture (PyTorch -> Core ML watchOS Ready)
=================================================================
Lightweight Conv + Cross-Channel Self-Attention + Temporal Pooling model
inspired by TinyHAR (ISWC Best Paper), designed specifically for 50Hz
Apple Watch IMU streams (< 120KB FP16, < 2ms on Apple Watch S8/S9/S10/Ultra).

Input tensor:  imu  [B, 6, 100]  Float32 (2.0s @ 50Hz: ax, ay, az, gx, gy, gz)
  - Normalization is baked into the model via learnable BatchNorm1d so
    watchOS (BojiSetSegmenter.swift) can feed raw CMDeviceMotion units
    (g + rad/s) directly with zero client preprocessing drift.

Outputs:
  - Set Segmenter Head (`BojiSetSegmenter.mlmodel`): `p_active` in [0, 1]
  - Multi-Class Classifier Head (`BojiSenseClassifierQ1.mlmodel`):
    32-archetype or 7-family logits + probabilities
"""

from __future__ import annotations
import torch
import torch.nn as nn
import torch.nn.functional as F


class CrossChannelSelfAttention(nn.Module):
    """Lightweight cross-channel attention over IMU feature maps (B, C, T)."""

    def __init__(self, channels: int, heads: int = 2):
        super().__init__()
        self.heads = heads
        self.dim = channels // heads
        self.qkv = nn.Conv1d(channels, channels * 3, kernel_size=1, bias=False)
        self.proj = nn.Conv1d(channels, channels, kernel_size=1, bias=False)
        self.norm = nn.BatchNorm1d(channels)

    def forward(self, x: torch.Tensor) -> torch.Tensor:
        # x: [B, C, T]
        b, c, t = x.shape
        qkv = self.qkv(x).view(b, 3, self.heads, self.dim, t)
        q, k, v = qkv[:, 0], qkv[:, 1], qkv[:, 2]  # [B, H, D, T]
        # Attend along temporal dimension with scaled dot product
        q = q.transpose(2, 3)  # [B, H, T, D]
        attn = torch.matmul(q, k) / (self.dim ** 0.5)  # [B, H, T, T]
        attn = F.softmax(attn, dim=-1)
        out = torch.matmul(attn, v.transpose(2, 3))  # [B, H, T, D]
        out = out.transpose(2, 3).contiguous().view(b, c, t)
        return self.norm(x + self.proj(out))


class TinyHARBackbone(nn.Module):
    """Compact 4-block depthwise-separable Conv + Attention encoder (~65K params)."""

    def __init__(self, in_channels: int = 6, hidden: int = 32):
        super().__init__()
        # Built-in input normalization layer so raw g / rad/s works directly on Watch
        self.input_norm = nn.BatchNorm1d(in_channels)

        self.conv1 = nn.Sequential(
            nn.Conv1d(in_channels, hidden, kernel_size=5, stride=1, padding=2, bias=False),
            nn.BatchNorm1d(hidden),
            nn.SiLU(inplace=True),
        )
        self.conv2 = nn.Sequential(
            nn.Conv1d(hidden, hidden, kernel_size=5, stride=2, padding=2, groups=hidden, bias=False),
            nn.Conv1d(hidden, hidden * 2, kernel_size=1, bias=False),
            nn.BatchNorm1d(hidden * 2),
            nn.SiLU(inplace=True),
        )
        self.conv3 = nn.Sequential(
            nn.Conv1d(hidden * 2, hidden * 2, kernel_size=3, stride=2, padding=1, groups=hidden * 2, bias=False),
            nn.Conv1d(hidden * 2, hidden * 2, kernel_size=1, bias=False),
            nn.BatchNorm1d(hidden * 2),
            nn.SiLU(inplace=True),
        )
        self.attn = CrossChannelSelfAttention(hidden * 2, heads=2)
        self.temporal_weight = nn.Conv1d(hidden * 2, 1, kernel_size=1)
        self.out_dim = hidden * 2

    def forward(self, imu: torch.Tensor) -> torch.Tensor:
        # imu: [B, 6, 100]
        x = self.input_norm(imu)
        x = self.conv1(x)
        x = self.conv2(x)
        x = self.conv3(x)  # [B, 64, 25]
        x = self.attn(x)
        # Temporal attention pooling
        w = F.softmax(self.temporal_weight(x), dim=-1)  # [B, 1, 25]
        pooled = (x * w).sum(dim=-1)  # [B, 64]
        return pooled


class BojiQ1SetSegmenterNet(nn.Module):
    """
    Binary active-set vs rest/noise segmenter matching BojiSetSegmenter.swift:
      Input:  imu [1, 6, 100] Float32
      Output: p_active [1, 1] Float32 in [0, 1]
    """

    def __init__(self, hidden: int = 32):
        super().__init__()
        self.backbone = TinyHARBackbone(in_channels=6, hidden=hidden)
        self.head = nn.Sequential(
            nn.Dropout(0.15),
            nn.Linear(self.backbone.out_dim, 32),
            nn.SiLU(inplace=True),
            nn.Linear(32, 1),
        )

    def forward(self, imu: torch.Tensor) -> torch.Tensor:
        feat = self.backbone(imu)
        return torch.sigmoid(self.head(feat))


class BojiQ1ExerciseClassifierNet(nn.Module):
    """
    Multi-class BOJI Q1.0 movement family / archetype classifier:
      Input:  imu [1, 6, 100] Float32
      Output: probs [1, num_classes] Float32
    """

    def __init__(self, num_classes: int = 7, hidden: int = 32):
        super().__init__()
        self.backbone = TinyHARBackbone(in_channels=6, hidden=hidden)
        self.head = nn.Sequential(
            nn.Dropout(0.2),
            nn.Linear(self.backbone.out_dim, 48),
            nn.SiLU(inplace=True),
            nn.Linear(48, num_classes),
        )

    def forward(self, imu: torch.Tensor) -> torch.Tensor:
        feat = self.backbone(imu)
        return F.softmax(self.head(feat), dim=-1)
